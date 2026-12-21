// voice_mixer.cs - mixes the voices of one conference (see docs/talk-technical.md, Conference). Compiled by
// voice_mixer_host.ps1 with Add-Type, so C# 5 only. ASCII only.
//
// Every headset publishes its microphone to MediaMTX (mic/<headset>, G.722 64 kbit/s, 20 ms packets, only while its
// player speaks). The mixer reads these paths, keeps the loudest speakers, and publishes one path per headset
// (<prefix>/<id>: everybody but this player) and one for the operators (<prefix>/ops).
// All listeners who do not speak get the same samples, computed once. Nothing is sent while nobody speaks, except a
// packet of zeros every 400 ms that keeps the connections alive. Each time somebody starts to speak the first packet
// has the RTP marker, and both ends start G.722 afresh: coder and decoder stay in step. L16 microphones are also read
// (tests with ffmpeg).
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

public static class VrhmVoiceFormat
{
    public const int Rate = 16000;
    public const int Frame = 320;              // 20 ms
    public const int FrameMs = 20;
    public const string SdpG722 = "m=audio 0 RTP/AVP 9\r\na=rtpmap:9 G722/8000\r\na=control:streamid=0\r\n";
}

// One RTSP connection to the local MediaMTX, RTP interleaved on the TCP connection.
public sealed class VrhmRtspLink : IDisposable
{
    private readonly Socket socket;
    private readonly Stream stream;
    private readonly string url;
    private int cseq;
    private readonly System.Diagnostics.Stopwatch alive = System.Diagnostics.Stopwatch.StartNew();
    private string session = "";

    public VrhmRtspLink(int port, string path)
    {
        url = "rtsp://127.0.0.1:" + port + "/" + path;
        socket = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp);
        socket.NoDelay = true;
        socket.SendBufferSize = 65536;
        socket.ReceiveTimeout = 5000;
        socket.SendTimeout = 1000;
        try { socket.Connect(new IPEndPoint(IPAddress.Loopback, port)); }
        catch { socket.Close(); throw; }
        stream = new BufferedStream(new NetworkStream(socket, false), 8192);
    }

    public void Dispose() { try { socket.Close(); } catch { } }

    private string ReadLine()
    {
        StringBuilder sb = new StringBuilder();
        while (true)
        {
            int b = stream.ReadByte();
            if (b < 0) { throw new IOException("closed by the server"); }
            if (b == '\n') { return sb.ToString().TrimEnd('\r'); }
            sb.Append((char)b);
            if (sb.Length > 4096) { throw new IOException("line too long"); }
        }
    }

    private void ReadFully(byte[] b, int n)
    {
        int got = 0;
        while (got < n)
        {
            int r = stream.Read(b, got, n - got);
            if (r <= 0) { throw new IOException("closed by the server"); }
            got += r;
        }
    }

    // Status line, headers (lower case names) and body of one response.
    private int ReadResponse(string first, Dictionary<string, string> headers, out string body)
    {
        string[] parts = first.Split(' ');
        int status = parts.Length > 1 ? int.Parse(parts[1], CultureInfo.InvariantCulture) : 0;
        while (true)
        {
            string line = ReadLine();
            if (line.Length == 0) { break; }
            int c = line.IndexOf(':');
            if (c > 0) { headers[line.Substring(0, c).Trim().ToLowerInvariant()] = line.Substring(c + 1).Trim(); }
        }
        body = "";
        string len;
        if (headers.TryGetValue("content-length", out len))
        {
            byte[] b = new byte[Math.Min(65536, int.Parse(len, CultureInfo.InvariantCulture))];
            ReadFully(b, b.Length);
            body = Encoding.ASCII.GetString(b);
        }
        return status;
    }

    private string Request(string method, string uri, string extra, string body)
    {
        StringBuilder sb = new StringBuilder();
        sb.Append(method).Append(' ').Append(uri).Append(" RTSP/1.0\r\nCSeq: ").Append(++cseq).Append("\r\nUser-Agent: VRHM-Mixer\r\n");
        if (session.Length > 0) { sb.Append("Session: ").Append(session).Append("\r\n"); }
        sb.Append(extra);
        if (body.Length > 0) { sb.Append("Content-Type: application/sdp\r\nContent-Length: ").Append(body.Length).Append("\r\n"); }
        sb.Append("\r\n").Append(body);
        socket.Send(Encoding.ASCII.GetBytes(sb.ToString()));
        Dictionary<string, string> h = new Dictionary<string, string>();
        string answer;
        int status = ReadResponse(ReadLine(), h, out answer);
        if (status != 200) { throw new IOException(method + " " + status); }
        string s;
        if (h.TryGetValue("session", out s)) { session = s.Split(';')[0]; }
        return answer;
    }

    public void Publish(string sdpMedia)
    {
        Request("ANNOUNCE", url, "", "v=0\r\no=- 0 0 IN IP4 127.0.0.1\r\ns=VRHM conference\r\nc=IN IP4 127.0.0.1\r\nt=0 0\r\n" + sdpMedia);
        Request("SETUP", url + "/streamid=0", "Transport: RTP/AVP/TCP;unicast;interleaved=0-1;mode=record\r\n", "");
        Request("RECORD", url, "Range: npt=0.000-\r\n", "");
    }

    // Starts reading; returns the media lines of the path.
    public string Play()
    {
        string sdp = Request("DESCRIBE", url, "Accept: application/sdp\r\n", "");
        string control = "";
        foreach (string raw in sdp.Split('\n'))
        {
            string l = raw.Trim();
            if (l.StartsWith("a=control:", StringComparison.Ordinal) && l != "a=control:*") { control = l.Substring(10); }
        }
        string target = control.StartsWith("rtsp://", StringComparison.Ordinal) ? control : url + "/" + control;
        Request("SETUP", target, "Transport: RTP/AVP/TCP;unicast;interleaved=0-1\r\n", "");
        Request("PLAY", url, "Range: npt=0.000-\r\n", "");
        return sdp;
    }

    // Next RTP packet; its length is returned (buffer is reused). Responses and RTCP are skipped. The server drops
    // a reader that says nothing for 60 s, hence the request every 20 s.
    public int ReadRtp(byte[] buffer)
    {
        byte[] head = new byte[3];
        while (true)
        {
            if (alive.ElapsedMilliseconds > 20000)
            {
                alive.Restart();
                socket.Send(Encoding.ASCII.GetBytes("GET_PARAMETER " + url + " RTSP/1.0\r\nCSeq: " + (++cseq) + "\r\nSession: " + session + "\r\n\r\n"));
            }
            int b = stream.ReadByte();
            if (b < 0) { throw new IOException("closed by the server"); }
            if (b == '$')
            {
                ReadFully(head, 3);
                int n = (head[1] << 8) | head[2];
                if (n > buffer.Length) { throw new IOException("packet too long"); }
                ReadFully(buffer, n);
                if (head[0] == 0 && n >= 12) { return n; }
            }
            else if (b == 'R')
            {
                string body;
                ReadResponse("R" + ReadLine(), new Dictionary<string, string>(), out body);
            }
            else { throw new IOException("unexpected data"); }
        }
    }

    public void Send(byte[] packet, int length) { socket.Send(packet, 0, length, SocketFlags.None); }

    // What a publisher receives does not matter, but a connection closed by the server must be seen.
    public bool IsClosed() { try { return socket.Poll(0, SelectMode.SelectRead) && socket.Available == 0; } catch { return true; } }
    public void Drain() { try { int n = Math.Min(4096, socket.Available); if (n > 0) { socket.Receive(new byte[n]); } } catch { } }
}

// The microphone of one headset: connection, short jitter buffer, level and automatic gain.
public sealed class VrhmVoiceInput
{
    private const int Slots = 64;
    public readonly string Id;
    private readonly string path;
    private readonly int port;
    private readonly int jitterMs;
    private readonly short[][] slot = new short[Slots][];
    private readonly long[] slotIndex = new long[Slots];
    private readonly object gate = new object();
    private readonly Thread thread;
    private VrhmRtspLink link;
    private volatile bool stop;
    private readonly VrhmG722 codec = new VrhmG722();
    private bool l16, playing;
    private long playIndex, newest, startAt;
    private int missing;
    private int extraMs;

    public volatile bool Connected;
    public volatile string Error = "";
    public long Packets, Lost, Late;
    // Mixer thread only.
    public float[] Block = new float[VrhmVoiceFormat.Frame];
    public bool HasBlock;
    public float Level, Gain = 4f, Ramp;
    public bool Chosen;
    public long ChosenUntil, DroppedUntil;
    public long SpokeMs;

    public VrhmVoiceInput(string id, string path, int port, int jitterMs)
    {
        Id = id; this.path = path; this.port = port; this.jitterMs = jitterMs;
        for (int i = 0; i < Slots; i++) { slotIndex[i] = -1; }
        thread = new Thread(Loop, 262144);
        thread.IsBackground = true;
        thread.Name = "VrhmConfIn_" + id;
        thread.Start();
    }

    public void Stop() { stop = true; VrhmRtspLink l = link; if (l != null) { l.Dispose(); } }

    private void Loop()
    {
        byte[] b = new byte[4096];
        while (!stop)
        {
            try
            {
                link = new VrhmRtspLink(port, path);
                string sdp = link.Play();
                l16 = sdp.IndexOf("L16/16000", StringComparison.OrdinalIgnoreCase) >= 0;
                codec.Reset();
                if (!l16 && sdp.IndexOf("G722/", StringComparison.OrdinalIgnoreCase) < 0) { throw new IOException("the microphone is not sent for a conference"); }
                Connected = true; Error = "";
                while (!stop) { int n = link.ReadRtp(b); Offer(b, n); }
            }
            catch (Exception e) { if (!stop) { Error = e.Message; } }
            Connected = false;
            if (link != null) { link.Dispose(); }
            for (int i = 0; i < 10 && !stop; i++) { Thread.Sleep(100); }
        }
    }

    private void Offer(byte[] b, int n)
    {
        int at = 12 + 4 * (b[0] & 0x0F);
        if (n - at != (l16 ? VrhmVoiceFormat.Frame * 2 : VrhmVoiceFormat.Frame / 2)) { return; }
        bool silent = true;
        for (int i = at; i < n && silent; i++) { silent = b[i] == 0; }
        Interlocked.Increment(ref Packets);
        if (silent) { return; }                       // keeps the connection alive, nobody speaks
        long index = (((uint)b[4] << 24) | ((uint)b[5] << 16) | ((uint)b[6] << 8) | b[7]) / (l16 ? VrhmVoiceFormat.Frame : VrhmVoiceFormat.Frame / 2);
        short[] pcm = new short[VrhmVoiceFormat.Frame];
        if (!l16) { if ((b[1] & 0x80) != 0) { codec.Reset(); } codec.Decode(b, at, n - at, pcm); }
        else { for (int i = 0; i < pcm.Length; i++) { pcm[i] = (short)((b[at + i * 2] << 8) | b[at + i * 2 + 1]); } }
        long now = VrhmVoiceMixer.Now();
        lock (gate)
        {
            if (!playing || index > playIndex + Slots - 8 || index < playIndex - Slots)
            {
                playing = true; playIndex = index; newest = index; missing = 0;
                startAt = now + jitterMs + extraMs;
            }
            if (index < playIndex) { Late++; extraMs = Math.Min(60, extraMs + 10); return; }
            slot[index % Slots] = pcm; slotIndex[index % Slots] = index;
            if (index > newest) { newest = index; }
        }
    }

    // Next 20 ms, or false when the player is silent.
    public bool Take(long now)
    {
        short[] pcm = null;
        lock (gate)
        {
            if (!playing || now < startAt) { return HasBlock = false; }
            if ((newest - playIndex) * VrhmVoiceFormat.FrameMs > jitterMs + extraMs + 80) { playIndex++; }     // too far behind: catch up
            long k = playIndex % Slots;
            if (slotIndex[k] == playIndex) { pcm = slot[k]; slotIndex[k] = -1; missing = 0; }
            else if (newest > playIndex) { Lost++; missing++; }
            else if (++missing > 3) { playing = false; if (extraMs > 0) { extraMs--; } return HasBlock = false; }
            playIndex++;
        }
        double sum = 0;
        for (int i = 0; i < Block.Length; i++) { float v = pcm == null ? 0f : pcm[i] / 32768f; Block[i] = v; sum += v * v; }
        float rms = (float)Math.Sqrt(sum / Block.Length);
        Level = Math.Max(rms, Level * 0.8f);
        return HasBlock = true;
    }

    // Brings every player to about the same loudness: down fast, up slowly, only while they speak.
    public void AutoGain()
    {
        if (Level < 0.0003f) { return; }
        float want = Math.Max(0.5f, Math.Min(24f, 0.12f / Level));
        Gain *= want < Gain ? 0.9f : 1.012f;
        Gain = Math.Max(0.5f, Math.Min(24f, Gain));
    }

    public string State()
    {
        return "{\"id\":\"" + Id + "\",\"connected\":" + (Connected ? "true" : "false") + ",\"speaking\":" + (Chosen ? "true" : "false")
            + ",\"levelDb\":" + Math.Round(20 * Math.Log10(Math.Max(HasBlock ? Level : 0, 1e-5))).ToString(CultureInfo.InvariantCulture)
            + ",\"packets\":" + Packets + ",\"lost\":" + Lost + ",\"late\":" + Late
            + ",\"error\":\"" + (Connected ? "" : Error.Replace("\\", "/").Replace("\"", "'").Replace("\r", " ").Replace("\n", " ")) + "\"}";
    }
}

// One published path. Send is called by the mixer thread only and drops the packet when the connection is not up.
public sealed class VrhmVoiceOutput
{
    public readonly string Id;
    public readonly VrhmG722 Codec = new VrhmG722();   // mixer thread: in use once this headset got a mix of its own
    public bool Own;
    private readonly string path;
    private readonly int port;
    private readonly byte[] packet = new byte[4 + 12 + VrhmVoiceFormat.Frame / 2];
    private readonly Thread thread;
    private volatile VrhmRtspLink link;
    private volatile bool stop;
    private ushort sequence;
    private uint ssrc;
    public volatile string Error = "";
    public long Packets;
    public bool Talking;                               // mixer thread: packets are being sent
    public int SinceSent;

    public VrhmVoiceOutput(string id, string path, int port)
    {
        Id = id; this.path = path; this.port = port;
        byte[] r = Guid.NewGuid().ToByteArray();
        ssrc = BitConverter.ToUInt32(r, 0); sequence = BitConverter.ToUInt16(r, 4);
        thread = new Thread(Loop, 262144);
        thread.IsBackground = true;
        thread.Name = "VrhmConfOut_" + id;
        thread.Start();
    }

    public bool Connected { get { return link != null; } }
    public void Stop() { stop = true; VrhmRtspLink l = link; if (l != null) { l.Dispose(); } }

    private void Loop()
    {
        while (!stop)
        {
            VrhmRtspLink l = null;
            try
            {
                l = new VrhmRtspLink(port, path);
                l.Publish(VrhmVoiceFormat.SdpG722);
                link = l; Error = "";
                while (!stop && link == l) { Thread.Sleep(500); if (l.IsClosed()) { throw new IOException("closed by the server"); } l.Drain(); }
            }
            catch (Exception e) { if (!stop) { Error = e.Message; } }
            link = null;
            if (l != null) { l.Dispose(); }
            for (int i = 0; i < 5 && !stop; i++) { Thread.Sleep(100); }
        }
    }

    public void Send(byte[] payload, int length, long frameIndex, bool marker)
    {
        VrhmRtspLink l = link;
        if (l == null) { return; }
        uint ts = (uint)(frameIndex * (VrhmVoiceFormat.Frame / 2));          // the RTP clock of G.722 is 8 kHz by convention
        int total = 12 + length;
        byte[] p = packet;
        p[0] = (byte)'$'; p[1] = 0; p[2] = (byte)(total >> 8); p[3] = (byte)total;
        p[4] = 0x80; p[5] = (byte)((marker ? 0x80 : 0) | 9);
        p[6] = (byte)(sequence >> 8); p[7] = (byte)sequence; sequence++;
        p[8] = (byte)(ts >> 24); p[9] = (byte)(ts >> 16); p[10] = (byte)(ts >> 8); p[11] = (byte)ts;
        p[12] = (byte)(ssrc >> 24); p[13] = (byte)(ssrc >> 16); p[14] = (byte)(ssrc >> 8); p[15] = (byte)ssrc;
        Buffer.BlockCopy(payload, 0, p, 16, length);
        try { l.Send(p, 16 + length); Packets++; }
        catch (Exception e) { Error = e.Message; link = null; }
    }
}

// G.722 at 64 kbit/s (ITU-T G.722, sub-band ADPCM), 16 kHz mono, one byte for two samples. One object codes or decodes
// one stream. The same code is in the Companion app (G722.kt).
public sealed class VrhmG722
{
    private static readonly int[] Q6 = { 0, 35, 72, 110, 150, 190, 233, 276, 323, 370, 422, 473, 530, 587, 650, 714, 786, 858, 940, 1023, 1121, 1219, 1339, 1458, 1612, 1765, 1980, 2195, 2557, 2919, 0, 0 };
    private static readonly int[] Iln = { 0, 63, 62, 31, 30, 29, 28, 27, 26, 25, 24, 23, 22, 21, 20, 19, 18, 17, 16, 15, 14, 13, 12, 11, 10, 9, 8, 7, 6, 5, 4, 0 };
    private static readonly int[] Ilp = { 0, 61, 60, 59, 58, 57, 56, 55, 54, 53, 52, 51, 50, 49, 48, 47, 46, 45, 44, 43, 42, 41, 40, 39, 38, 37, 36, 35, 34, 33, 32, 0 };
    private static readonly int[] Wl = { -60, -30, 58, 172, 334, 538, 1198, 3042 };
    private static readonly int[] Rl42 = { 0, 7, 6, 5, 4, 3, 2, 1, 7, 6, 5, 4, 3, 2, 1, 0 };
    private static readonly int[] Ilb = { 2048, 2093, 2139, 2186, 2233, 2282, 2332, 2383, 2435, 2489, 2543, 2599, 2656, 2714, 2774, 2834, 2896, 2960, 3025, 3091, 3158, 3228, 3298, 3371, 3444, 3520, 3597, 3676, 3756, 3838, 3922, 4008 };
    private static readonly int[] Qm4 = { 0, -20456, -12896, -8968, -6288, -4240, -2584, -1200, 20456, 12896, 8968, 6288, 4240, 2584, 1200, 0 };
    private static readonly int[] Qm6 = { -136, -136, -136, -136, -24808, -21904, -19008, -16704, -14984, -13512, -12280, -11192, -10232, -9360, -8576, -7856, -7192, -6576, -6000, -5456, -4944, -4464, -4008, -3576, -3168, -2776, -2400, -2032, -1688, -1360, -1040, -728, 24808, 21904, 19008, 16704, 14984, 13512, 12280, 11192, 10232, 9360, 8576, 7856, 7192, 6576, 6000, 5456, 4944, 4464, 4008, 3576, 3168, 2776, 2400, 2032, 1688, 1360, 1040, 728, 432, 136, -432, -136 };
    private static readonly int[] Qm2 = { -7408, -1616, 7408, 1616 };
    private static readonly int[] Qmf = { 3, -11, 12, 32, -210, 951, 3876, -805, 362, -156, 53, -11 };
    private static readonly int[] Ihn = { 0, 1, 0 }, Ihp = { 0, 3, 2 }, Wh = { 0, -214, 798 }, Rh2 = { 2, 1, 2, 1 };

    private sealed class Band
    {
        public int S, Sz, Nb, Det;
        public int[] R = new int[3], A = new int[3], Ap = new int[3], P = new int[3], D = new int[7], B = new int[7], Bp = new int[7];
        public void Set(Band o)
        {
            S = o.S; Sz = o.Sz; Nb = o.Nb; Det = o.Det;
            o.R.CopyTo(R, 0); o.A.CopyTo(A, 0); o.Ap.CopyTo(Ap, 0); o.P.CopyTo(P, 0); o.D.CopyTo(D, 0); o.B.CopyTo(B, 0); o.Bp.CopyTo(Bp, 0);
        }
    }
    private readonly Band low = new Band(), high = new Band();
    private readonly int[] x = new int[24];

    public VrhmG722() { low.Det = 32; high.Det = 8; }
    private static readonly VrhmG722 Fresh = new VrhmG722();
    public void Reset() { Set(Fresh); }
    public void Set(VrhmG722 o) { low.Set(o.low); high.Set(o.high); o.x.CopyTo(x, 0); }

    private static int Sat(int v) { return v > 32767 ? 32767 : v < -32768 ? -32768 : v; }

    private static void Adapt(Band b, int d)
    {
        int i, w1, w2, w3;
        b.D[0] = d; b.R[0] = Sat(b.S + d); b.P[0] = Sat(b.Sz + d);
        int s0 = b.P[0] >> 15, s1 = b.P[1] >> 15, s2 = b.P[2] >> 15;
        w1 = Sat(b.A[1] << 2);
        w2 = s0 == s1 ? -w1 : w1;
        if (w2 > 32767) { w2 = 32767; }
        w3 = (w2 >> 7) + (s0 == s2 ? 128 : -128) + ((b.A[2] * 32512) >> 15);
        b.Ap[2] = Math.Max(-12288, Math.Min(12288, w3));
        w1 = s0 == s1 ? 192 : -192;
        b.Ap[1] = Sat(w1 + ((b.A[1] * 32640) >> 15));
        w3 = Sat(15360 - b.Ap[2]);
        b.Ap[1] = Math.Max(-w3, Math.Min(w3, b.Ap[1]));
        w1 = d == 0 ? 0 : 128;
        int sd = d >> 15;
        for (i = 1; i < 7; i++) { b.Bp[i] = Sat(((b.D[i] >> 15) == sd ? w1 : -w1) + ((b.B[i] * 32640) >> 15)); }
        for (i = 6; i > 0; i--) { b.D[i] = b.D[i - 1]; b.B[i] = b.Bp[i]; }
        for (i = 2; i > 0; i--) { b.R[i] = b.R[i - 1]; b.P[i] = b.P[i - 1]; b.A[i] = b.Ap[i]; }
        int sp = Sat(((b.A[1] * Sat(b.R[1] + b.R[1])) >> 15) + ((b.A[2] * Sat(b.R[2] + b.R[2])) >> 15));
        b.Sz = 0;
        for (i = 6; i > 0; i--) { b.Sz += (b.B[i] * Sat(b.D[i] + b.D[i])) >> 15; }
        b.Sz = Sat(b.Sz);
        b.S = Sat(sp + b.Sz);
    }

    private static void Scale(Band b, int add, int max, int shift)
    {
        b.Nb = Math.Max(0, Math.Min(max, ((b.Nb * 127) >> 7) + add));
        int w1 = (b.Nb >> 6) & 31, w2 = shift - (b.Nb >> 11);
        b.Det = (w2 < 0 ? Ilb[w1] << -w2 : Ilb[w1] >> w2) << 2;
    }

    public int Encode(float[] pcm, byte[] output)
    {
        int n = 0;
        for (int j = 0; j + 1 < pcm.Length; j += 2)
        {
            int i;
            Array.Copy(x, 2, x, 0, 22);
            x[22] = Sat((int)(pcm[j] * 32767f)); x[23] = Sat((int)(pcm[j + 1] * 32767f));
            int odd = 0, even = 0;
            for (i = 0; i < 12; i++) { odd += x[2 * i] * Qmf[i]; even += x[2 * i + 1] * Qmf[11 - i]; }
            int lo = (even + odd) >> 14, hi = (even - odd) >> 14;
            int e = Sat(lo - low.S), w = e >= 0 ? e : -(e + 1);
            for (i = 1; i < 30; i++) { if (w < ((Q6[i] * low.Det) >> 12)) { break; } }
            int il = e < 0 ? Iln[i] : Ilp[i], ril = il >> 2;
            int d = (low.Det * Qm4[ril]) >> 15;
            Scale(low, Wl[Rl42[ril]], 18432, 8);
            Adapt(low, d);
            e = Sat(hi - high.S); w = e >= 0 ? e : -(e + 1);
            int mih = w >= ((564 * high.Det) >> 12) ? 2 : 1, ih = e < 0 ? Ihn[mih] : Ihp[mih];
            d = (high.Det * Qm2[ih]) >> 15;
            Scale(high, Wh[Rh2[ih]], 22528, 10);
            Adapt(high, d);
            output[n++] = (byte)((ih << 6) | il);
        }
        return n;
    }

    public void Decode(byte[] input, int at, int length, short[] pcm)
    {
        for (int j = 0; j < length; j++)
        {
            int code = input[at + j], il = code & 63, ril = il >> 2, ih = code >> 6, i;
            int lo = Math.Max(-16384, Math.Min(16383, low.S + ((low.Det * Qm6[il]) >> 15)));
            int d = (low.Det * Qm4[ril]) >> 15;
            Scale(low, Wl[Rl42[ril]], 18432, 8);
            Adapt(low, d);
            d = (high.Det * Qm2[ih]) >> 15;
            int hi = Math.Max(-16384, Math.Min(16383, high.S + d));
            Scale(high, Wh[Rh2[ih]], 22528, 10);
            Adapt(high, d);
            Array.Copy(x, 2, x, 0, 22);
            x[22] = lo + hi; x[23] = lo - hi;
            int a = 0, b = 0;
            for (i = 0; i < 12; i++) { b += x[2 * i] * Qmf[i]; a += x[2 * i + 1] * Qmf[11 - i]; }
            pcm[2 * j] = (short)Sat(a >> 11); pcm[2 * j + 1] = (short)Sat(b >> 11);
        }
    }
}

// Two headsets in the same room: the microphone of one also hears the player of the other. Compares the voices of two
// speakers (whitened cross-correlation, 8 kHz) and tells when one is a copy of the other.
public static class VrhmVoiceMatch
{
    private const int N = 16384;
    public const int Window = 4096;                    // 0.5 s at 8 kHz
    public const int MaxLag = 4000;                    // 0.5 s
    public const float Same = 13f;                    // copies of one voice score 25 and more, different voices at most 10
    private static readonly float[] Cos = new float[N / 2], Sin = new float[N / 2];

    static VrhmVoiceMatch() { for (int i = 0; i < N / 2; i++) { Cos[i] = (float)Math.Cos(2 * Math.PI * i / N); Sin[i] = (float)-Math.Sin(2 * Math.PI * i / N); } }

    // Peak over the background of the last Window samples of a in the last Window + 2 * MaxLag samples of b;
    // lag = how much later (in samples) a has it.
    public static float Peak(float[] a, float[] b, out int lag)
    {
        float[] re = new float[N], im = new float[N];
        int lb = Window + 2 * MaxLag;
        Array.Copy(a, a.Length - Window - MaxLag, re, 0, Window);          // middle of b
        Array.Copy(b, b.Length - lb, im, 0, lb);
        Fft(re, im);
        float[] cr = new float[N], ci = new float[N];
        for (int k = 0; k < N; k++)
        {
            float hz = Math.Min(k, N - k) * 8000f / N;
            if (hz < 250 || hz > 3300) { continue; }
            int j = (N - k) & (N - 1);
            float ar = (re[k] + re[j]) / 2, ai = (im[k] - im[j]) / 2, br = (im[k] + im[j]) / 2, bi = (re[j] - re[k]) / 2;
            float x = br * ar + bi * ai, y = bi * ar - br * ai, g = 1f / ((float)Math.Sqrt(x * x + y * y) + 1e-12f);
            cr[k] = x * g; ci[k] = -y * g;
        }
        Fft(cr, ci);
        double sum = 0; float best = 0; int at = 0;
        for (int k = 0; k <= 2 * MaxLag; k++) { float v = Math.Abs(cr[k]); sum += v * v; if (v > best) { best = v; at = k; } }
        lag = MaxLag - at;
        return best / (float)Math.Max(1e-9, Math.Sqrt(sum / (2 * MaxLag + 1)));
    }

    private static void Fft(float[] re, float[] im)
    {
        int j = 0;
        for (int i = 1; i < N; i++)
        {
            int b = N >> 1;
            for (; (j & b) != 0; b >>= 1) { j ^= b; }
            j ^= b;
            if (i < j) { float t = re[i]; re[i] = re[j]; re[j] = t; t = im[i]; im[i] = im[j]; im[j] = t; }
        }
        for (int len = 2; len <= N; len <<= 1)
        {
            int half = len >> 1, step = N / len;
            for (int i = 0; i < N; i += len)
            {
                for (int k = i, w = 0; k < i + half; k++, w += step)
                {
                    int q = k + half;
                    float c = Cos[w], s = Sin[w], xr = re[q] * c - im[q] * s, xi = re[q] * s + im[q] * c;
                    re[q] = re[k] - xr; im[q] = im[k] - xi; re[k] += xr; im[k] += xi;
                }
            }
        }
    }
}

public sealed class VrhmVoiceMixer
{
    // Windows 11 ignores timeBeginPeriod in a process without a visible window (Sleep then lasts up to 15 ms), a high
    // resolution waitable timer is not affected.
    [DllImport("kernel32.dll", SetLastError = true)] private static extern IntPtr CreateWaitableTimerExW(IntPtr attributes, IntPtr name, uint flags, uint access);
    [DllImport("kernel32.dll")] private static extern bool SetWaitableTimer(IntPtr timer, ref long due, int period, IntPtr routine, IntPtr arg, bool resume);
    [DllImport("kernel32.dll")] private static extern uint WaitForSingleObject(IntPtr handle, uint ms);
    [DllImport("kernel32.dll")] private static extern bool CloseHandle(IntPtr handle);
    private static readonly Stopwatch Clock = Stopwatch.StartNew();
    public static long Now() { return Clock.ElapsedMilliseconds; }

    private const int KeepAliveFrames = 20;            // 400 ms
    private const int TailFrames = 6;                  // silence sent after the last voice, so that it ends cleanly
    private const int SpeakerHoldMs = 400;
    private const float NearGain = 0.05f;              // -26 dB: two players who hear each other without the headset
    private const int NearMs = 60000, DropMs = 1500;
    private const int History = VrhmVoiceMatch.Window + 2 * VrhmVoiceMatch.MaxLag;

    private readonly int port, jitterMs;
    private readonly string prefix;
    private readonly object sync = new object();
    private readonly Dictionary<string, VrhmVoiceInput> inputs = new Dictionary<string, VrhmVoiceInput>();
    private readonly Dictionary<string, VrhmVoiceOutput> outputs = new Dictionary<string, VrhmVoiceOutput>();
    private readonly Dictionary<string, float[]> past = new Dictionary<string, float[]>();      // last second of each speaker, 8 kHz
    private readonly Dictionary<string, long> near = new Dictionary<string, long>();            // "a|b" (a < b) -> until
    private readonly Dictionary<string, int> sameLag = new Dictionary<string, int>();
    private readonly VrhmVoiceOutput ops;
    private readonly VrhmG722 shared = new VrhmG722();          // what everybody who does not speak gets
    private readonly Thread thread, matcher;
    private volatile bool stop;
    private volatile bool paused;
    private volatile int maxSpeakers;
    private long ticks, lateTicks, busyTicks, personal;
    private double mixMs, mixMaxMs;
    private volatile string[] speaking = new string[0];

    public VrhmVoiceMixer(int rtspPort, string prefix, int maxSpeakers, int jitterMs)
    {
        port = rtspPort; this.prefix = prefix; this.jitterMs = Math.Max(0, Math.Min(200, jitterMs));
        MaxSpeakers = maxSpeakers;
        ops = new VrhmVoiceOutput("ops", prefix + "/ops", port);
        thread = new Thread(Loop); thread.IsBackground = true; thread.Priority = ThreadPriority.Highest; thread.Name = "VrhmConfMixer"; thread.Start();
        matcher = new Thread(MatchLoop); matcher.IsBackground = true; matcher.Priority = ThreadPriority.BelowNormal; matcher.Name = "VrhmConfMatch"; matcher.Start();
    }

    public int MaxSpeakers { get { return maxSpeakers; } set { maxSpeakers = Math.Max(1, Math.Min(16, value)); } }
    // Paused: nobody is heard (an announcement).
    public bool Paused { get { return paused; } set { paused = value; } }

    // The headsets of the conference: ids and their microphone paths, in the same order.
    public void SetMembers(string[] ids, string[] micPaths)
    {
        lock (sync)
        {
            HashSet<string> wanted = new HashSet<string>(ids);
            foreach (string id in new List<string>(inputs.Keys))
            {
                if (wanted.Contains(id)) { continue; }
                inputs[id].Stop(); inputs.Remove(id); outputs[id].Stop(); outputs.Remove(id); past.Remove(id);
            }
            for (int i = 0; i < ids.Length; i++)
            {
                if (inputs.ContainsKey(ids[i])) { continue; }
                inputs[ids[i]] = new VrhmVoiceInput(ids[i], micPaths[i], port, jitterMs);
                outputs[ids[i]] = new VrhmVoiceOutput(ids[i], prefix + "/" + ids[i], port);
            }
        }
    }

    public void Stop()
    {
        stop = true;
        thread.Join(500);
        lock (sync)
        {
            foreach (VrhmVoiceInput i in inputs.Values) { i.Stop(); }
            foreach (VrhmVoiceOutput o in outputs.Values) { o.Stop(); }
        }
        ops.Stop();
    }

    private static string Pair(string a, string b) { return string.CompareOrdinal(a, b) < 0 ? a + "|" + b : b + "|" + a; }

    private void Loop()
    {
        IntPtr timer = CreateWaitableTimerExW(IntPtr.Zero, IntPtr.Zero, 2, 0x1F0003);
        try
        {
            long start = Now(), frame = 0;
            while (!stop)
            {
                long due = start + frame * VrhmVoiceFormat.FrameMs, now = Now();
                if (now < due)
                {
                    long wait = -(due - now) * 10000;
                    if (timer == IntPtr.Zero || !SetWaitableTimer(timer, ref wait, 0, IntPtr.Zero, IntPtr.Zero, false)) { Thread.Sleep((int)Math.Max(1, due - now)); }
                    else { WaitForSingleObject(timer, 100); }
                    continue;
                }
                if (now - due > 200) { lateTicks++; start += now - due; }                 // the PC was asleep or stuck: do not run after it
                else if (now - due > 10) { lateTicks++; }
                long t0 = Stopwatch.GetTimestamp();
                try { lock (sync) { Tick(frame, now); } } catch (Exception e) { LastError = e.Message; }
                double ms = (Stopwatch.GetTimestamp() - t0) * 1000.0 / Stopwatch.Frequency;
                mixMs += (ms - mixMs) * 0.02; if (ms > mixMaxMs) { mixMaxMs = ms; }
                frame++; ticks++;
            }
        }
        finally { if (timer != IntPtr.Zero) { CloseHandle(timer); } }
    }
    public volatile string LastError = "";

    private readonly float[] all = new float[VrhmVoiceFormat.Frame];
    private readonly float[] mine = new float[VrhmVoiceFormat.Frame];
    private readonly byte[] common = new byte[VrhmVoiceFormat.Frame / 2], own = new byte[VrhmVoiceFormat.Frame / 2], zero = new byte[VrhmVoiceFormat.Frame / 2];
    private readonly List<VrhmVoiceInput> heard = new List<VrhmVoiceInput>();
    private readonly float[] loud = new float[VrhmVoiceFormat.Frame];
    private readonly VrhmG722 before = new VrhmG722();
    private int tail;

    private void Tick(long frame, long now)
    {
        // Who speaks: the loudest ones, the present speakers being preferred so that nobody is cut in the middle of a word.
        List<VrhmVoiceInput> can = new List<VrhmVoiceInput>();
        foreach (VrhmVoiceInput i in inputs.Values)
        {
            bool has = i.Take(now);
            if (has) { i.AutoGain(); Remember(i); if (now >= i.DroppedUntil && !paused) { can.Add(i); continue; } }
            i.Chosen = false;
        }
        can.Sort(delegate (VrhmVoiceInput a, VrhmVoiceInput b) { return Score(b, now).CompareTo(Score(a, now)); });
        for (int k = 0; k < can.Count; k++)
        {
            bool chosen = k < maxSpeakers;
            if (chosen && !can[k].Chosen) { can[k].ChosenUntil = now + SpeakerHoldMs; }
            can[k].Chosen = chosen;
        }
        // Voices with their gain and a 20 ms fade at both ends.
        heard.Clear();
        Array.Clear(all, 0, all.Length);
        foreach (VrhmVoiceInput i in inputs.Values)
        {
            float to = i.Chosen ? 1f : 0f, from = i.Ramp;
            i.Ramp = to;
            if (!i.HasBlock || (to == 0f && from == 0f)) { i.Ramp = 0f; continue; }
            for (int s = 0; s < all.Length; s++) { float v = i.Block[s] * i.Gain * (from + (to - from) * s / all.Length); i.Block[s] = v; all[s] += v; }
            i.SpokeMs += VrhmVoiceFormat.FrameMs;
            heard.Add(i);
        }
        string[] names = new string[heard.Count];
        for (int k = 0; k < names.Length; k++) { names[k] = heard[k].Id; }
        speaking = names;
        bool first = tail == 0 && heard.Count > 0;
        if (heard.Count > 0) { tail = TailFrames; busyTicks++; } else if (tail > 0) { tail--; }

        // Own encoders start as a copy of the shared one, so the headset that decodes notices nothing; they are kept
        // until everybody is silent, when all start afresh.
        Limit(all, loud);
        ops.Codec.Encode(loud, common);
        ops.Send(common, common.Length, frame, frame == 0);         // without pauses: a browser takes a pause for network delay
        if (first) { shared.Reset(); foreach (VrhmVoiceOutput o in outputs.Values) { o.Own = false; } }
        before.Set(shared);
        if (tail > 0) { shared.Encode(loud, common); }
        foreach (VrhmVoiceOutput o in outputs.Values)
        {
            if (tail == 0)
            {
                if (++o.SinceSent >= KeepAliveFrames) { o.SinceSent = 0; o.Send(zero, zero.Length, frame, false); }
                continue;
            }
            o.SinceSent = 0;
            byte[] data = common;
            bool changed = false;
            if (heard.Count > 0)
            {
                foreach (VrhmVoiceInput i in heard)
                {
                    float keep = 1f; long until;
                    if (i.Id == o.Id) { keep = 0f; }
                    else if (near.Count > 0 && near.TryGetValue(Pair(i.Id, o.Id), out until) && now < until) { keep = NearGain; }
                    if (keep == 1f) { continue; }
                    if (!changed) { Array.Copy(all, mine, all.Length); changed = true; }
                    for (int s = 0; s < mine.Length; s++) { mine[s] -= i.Block[s] * (1f - keep); }
                }
            }
            if (changed && !o.Own) { o.Own = true; o.Codec.Set(before); }
            if (o.Own)
            {
                if (changed) { Limit(mine, mine); }
                o.Codec.Encode(changed ? mine : loud, own); data = own; personal++;
            }
            o.Send(data, data.Length, frame, first);
        }
    }

    private static float Score(VrhmVoiceInput i, long now) { return i.Level * i.Gain * (i.Chosen ? (now < i.ChosenUntil ? 100f : 2f) : 1f); }

    // Rounds the peaks off instead of cutting them.
    private static void Limit(float[] x, float[] y)
    {
        for (int i = 0; i < x.Length; i++)
        {
            float v = x[i], a = Math.Abs(v);
            if (a > 0.7f) { v = Math.Sign(v) * (0.7f + 0.3f * (float)Math.Tanh((a - 0.7f) / 0.3f)); }
            y[i] = v;
        }
    }

    // 8 kHz copy of what each player says, silence included, for the comparison. 1.5 s.
    private void Remember(VrhmVoiceInput i)
    {
        float[] p;
        if (!past.TryGetValue(i.Id, out p)) { p = new float[History + 1]; past[i.Id] = p; lastFrame[i.Id] = ticks; }
        int half = VrhmVoiceFormat.Frame / 2;
        long gap = Math.Min(ticks - lastFrame[i.Id], History / half + 1);
        lastFrame[i.Id] = ticks;
        for (; gap > 1; gap--) { Array.Copy(p, half, p, 0, p.Length - half); Array.Clear(p, p.Length - half, half); }
        Array.Copy(p, half, p, 0, p.Length - half);
        for (int s = 0; s < half; s++) { p[p.Length - half + s] = (i.Block[s * 2] + i.Block[s * 2 + 1]) / 2; }
    }
    private readonly Dictionary<string, long> lastFrame = new Dictionary<string, long>();

    private void MatchLoop()
    {
        while (!stop)
        {
            Thread.Sleep(250);
            List<VrhmVoiceInput> who = new List<VrhmVoiceInput>();
            List<float[]> sound = new List<float[]>();
            lock (sync)
            {
                foreach (VrhmVoiceInput i in inputs.Values)
                {
                    float[] p;
                    if (i.HasBlock && who.Count < 8 && past.TryGetValue(i.Id, out p)) { who.Add(i); sound.Add((float[])p.Clone()); }
                }
            }
            for (int a = 0; a < who.Count; a++)
            {
                for (int b = a + 1; b < who.Count; b++)
                {
                    int lag, before; string key = Pair(who[a].Id, who[b].Id);
                    float peak = VrhmVoiceMatch.Peak(sound[a], sound[b], out lag);
                    bool same = peak >= VrhmVoiceMatch.Same && sameLag.TryGetValue(key, out before) && Math.Abs(before - lag) < 40;
                    if (peak >= VrhmVoiceMatch.Same) { sameLag[key] = lag; } else { sameLag.Remove(key); }
                    if (!same) { continue; }
                    long now = Now();
                    lock (sync)
                    {
                        // The same voice twice: keep the microphone that hears it louder.
                        VrhmVoiceInput weak = who[a].Level < who[b].Level ? who[a] : who[b];
                        weak.DroppedUntil = now + DropMs;
                        near[key] = now + NearMs;
                        copies++;
                    }
                }
            }
        }
    }
    private long copies;

    public string State()
    {
        StringBuilder sb = new StringBuilder();
        lock (sync)
        {
            int inOk = 0, outOk = 0; long sent = ops.Packets;
            foreach (VrhmVoiceInput i in inputs.Values) { if (i.Connected) { inOk++; } }
            foreach (VrhmVoiceOutput o in outputs.Values) { if (o.Connected) { outOk++; } sent += o.Packets; }
            long now = Now(); int pairs = 0;
            StringBuilder nearText = new StringBuilder();
            foreach (KeyValuePair<string, long> n in near) { if (n.Value > now) { nearText.Append(pairs++ > 0 ? "," : "").Append('"').Append(n.Key).Append('"'); } }
            sb.Append("{\"members\":").Append(inputs.Count).Append(",\"inputs\":").Append(inOk).Append(",\"outputs\":").Append(outOk)
              .Append(",\"ops\":").Append(ops.Connected ? "true" : "false").Append(",\"paused\":").Append(paused ? "true" : "false")
              .Append(",\"speaking\":[").Append(speaking.Length > 0 ? "\"" + string.Join("\",\"", speaking) + "\"" : "").Append("]")
              .Append(",\"near\":[").Append(nearText).Append("]")
              .Append(",\"ticks\":").Append(ticks).Append(",\"lateTicks\":").Append(lateTicks).Append(",\"busyTicks\":").Append(busyTicks)
              .Append(",\"personalMixes\":").Append(personal).Append(",\"packetsSent\":").Append(sent).Append(",\"copies\":").Append(copies)
              .Append(",\"mixMs\":").Append(mixMs.ToString("0.000", CultureInfo.InvariantCulture)).Append(",\"mixMaxMs\":").Append(mixMaxMs.ToString("0.0", CultureInfo.InvariantCulture))
              .Append(",\"error\":\"").Append(LastError.Replace("\\", "/").Replace("\"", "'")).Append("\",\"headsets\":[");
            int k = 0;
            foreach (VrhmVoiceInput i in inputs.Values) { if (k++ > 0) { sb.Append(','); } sb.Append(i.State()); }
            sb.Append("]}");
        }
        return sb.ToString();
    }
}
