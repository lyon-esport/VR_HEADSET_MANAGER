# Power API

[← Back to documentation home](index.md)

Restart or shut down the headsets, the kiosk screens, the VRHM application and the PC that runs it, from a script, a Stream Deck or any HTTP tool. The same orders are in the console (**X** Power on the main screen, `00` / `000`) and in the web interface (**Shutdown All**, Help & Diagnostics).

---

### Security: the `X-VRHM-Action` header

Every route on this page answers **403** unless the POST carries the header:

```
X-VRHM-Action: power
```

A web page of another site cannot send this header to VRHM (the browser would need a CORS permission these routes never give), so a page open in an operator's browser cannot reboot or power off anything. The VRHM pages, the Stream Deck plugin and the test harness send it. A request that comes from a browser must also come from the VRHM page itself (`Origin` = the VRHM address, over HTTP or HTTPS). These routes are on the local network only, with no password: keep the VRHM port closed to the internet.

### One call for everything: `POST /api/power`

```json
{
  "action":   "restart",          // "restart" or "shutdown" (required)
  "headsets": "all",              // "all", or a list of headset names or IDs
  "kiosks":   [1, 3],             // "all", or a list of kiosk screen IDs
  "app":      false,              // also restart / stop the VRHM application
  "host":     false,              // also restart / shut down this PC (implies app)
  "confirm":  "YES",              // required when host is true
  "dryRun":   false               // true: answer what would be done, do nothing
}
```

- Headsets and kiosk screens get the order **at the same time**. Headsets: `adb reboot` / `adb reboot -p`. Kiosk screens: through the kiosk agent, or the kiosk browser for a screen without an agent (see [Kiosk screens](kiosk-screens.md)).
- When `app` or `host` is set, each kiosk agent is given up to 15 s to collect its order, the answer is sent, **then** the application restarts / stops.
- `host`: the PC restarts or shuts down **30 s** later (Windows `shutdown.exe`), after the application has stopped. A PC that is shut down must be turned back on by hand.
- Headset names take spaces or underscores (`Q3 RED` or `Q3_RED`).

Answer (200):

```json
{ "ok": true, "action": "restart", "dryRun": false,
  "headsets": [ { "name": "Q3_RED", "id": 1, "ok": true, "error": "" } ],
  "kiosks":   [ { "id": 1, "name": "Entrance", "ok": true, "method": "agent", "delivered": true, "error": null } ],
  "unknownHeadsets": [], "unknownKiosks": [], "app": "", "host": "" }
```

A device with `"ok": false` did not take the order (offline headset, unreachable kiosk). A bad order answers **400** `{ "ok": false, "error": "..." }`.

#### Examples (PowerShell)

```powershell
$h = @{ 'X-VRHM-Action' = 'power' }
$u = 'http://localhost:8080/api/power'
# Restart every headset and every kiosk screen
Invoke-RestMethod $u -Method Post -Headers $h -ContentType 'application/json' -Body '{"action":"restart","headsets":"all","kiosks":"all"}'
# Restart the application only
Invoke-RestMethod $u -Method Post -Headers $h -ContentType 'application/json' -Body '{"action":"restart","app":true}'
# Shut everything down: headsets, kiosks, the app and this PC
Invoke-RestMethod $u -Method Post -Headers $h -ContentType 'application/json' -Body '{"action":"shutdown","headsets":"all","kiosks":"all","host":true,"confirm":"YES"}'
```

With curl: `curl -X POST -H "X-VRHM-Action: power" -H "Content-Type: application/json" -d "{\"action\":\"restart\",\"headsets\":\"all\"}" http://localhost:8080/api/power`

### Single-purpose routes

They all need the same header.

| Route | Body | Does |
|---|---|---|
| `POST /api/app-restart` | none | Restarts the VRHM application (console `00`) |
| `POST /api/app-shutdown` | none | Stops the VRHM application (console `0`) |
| `POST /api/host-shutdown` | none | Shuts this PC down in 30 s, after stopping the app (console `000` + `YES`) |
| `POST /api/restartwebserver` | none | Restarts the web server only |
| `POST /api/reboot` | `{"name":"Q3_RED"}` | Restarts one headset |
| `POST /api/shutdown` | `{"name":"Q3_RED"}` | Powers one headset off |
| `POST /api/shutdown-all` | `{"headsets":[...], "kiosks":[ids], "alsoShutdownApp":bool}` | Powers off headsets (all when `headsets` is missing) and the listed kiosk screens |
| `POST /api/kiosks/power` | `{"id":1, "action":"reboot"}` | `reboot`, `shutdown` or `browser-restart` of one kiosk screen |

### Console

- **X** on the main screen opens **Power**: restart or shut down every headset, every kiosk screen, or both, and *Shut down everything* (headsets, kiosks, the app and the PC, asks `YES`).
- `00` restarts the application, `000` shuts the PC down (`YES`) or restarts it (`REBOOT`).
