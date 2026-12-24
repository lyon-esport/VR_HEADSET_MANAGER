// Shared state of the plugin: ONE poller for the whole deck (not one per key).
//   /api/headsets         every 10 s (registry: id, name, model, profile; display order)
//   /api/headsets-status  every 1.5 s (live status)
//   /api/timer status     every 1 s, only for headsets that have a visible timer key
// Keys subscribe with onChange() and redraw from the store.

import streamDeck from "@elgato/streamdeck";
import { EventEmitter } from "node:events";
import { displayName, get } from "./api";
import { effectivePage, pageCount, pageSlot, parseLevels, type VoiceLevels } from "./nav-math";

export type Headset = {
	ID: number;
	Name: string;
	Model: string;
	Brand?: string;
	ScrcpyProfile: string;
	scrcpy_AutoRestart: string;
	Record: string;
};

export type HeadsetStatus = {
	id: number;
	name: string;
	display_name: string;
	ping: boolean;
	adb: boolean;
	adb_transport?: string;
	scrcpy: boolean;
	scrcpy_starting?: boolean;
	record: boolean;
	scrcpy_auto_restart: boolean;
	battery: string;
	charging?: boolean;
	plugged?: string | null;
	running_app?: string;
	running_app_icon?: string;
	capture_black?: boolean;
};

export type TimerStatus = { active: boolean; paused: boolean; value: string; minutes: number; seconds: number; mode: string };

/** Push to talk (GET /api/voice/state, /api/voice/groups): an operator talking to a target. */
export type VoiceOperator = {
	operator: string;
	path: string;
	targetType: string;
	targetId: number;
	targetName: string;
	headsetIds: number[];
	announce: boolean;
	elapsedSec: number;
};
export type VoiceState = { enabled: boolean; operators: VoiceOperator[]; maxTalkSec: number };
export type VoiceGroup = { id: number; name: string; color: string; headsetIds: number[] };
/** A Talk page known to the server (GET /api/voice/state registry). */
export type VoiceRegistryEntry = { device: string; name: string; path: string; connected: boolean; active: boolean };
/** What the Talk page of this computer's operator does (GET /api/voice/remote-ptt state); null = no page reported in 30 s. */
export type TalkPageState = { joined: { type: string; id: number } | null; muted: boolean; mode: "phone" | "walkie"; talking: boolean } | null;
/** Target of the Sound manager page: the selected headset, a voice group or all. */
export type TalkTarget = { type: "headset" | "group" | "all"; id: number };

/** Values read from /api/headset-settings (slow, ADB), cached per headset id. */
export type HeadsetLevels = { soundLevel?: number; brightness?: number; at: number; raw?: any };

/** Longest gap between two "change" events while the status does not move. */
const STATUS_HEARTBEAT_MS = 5000;
/** The status poll is restarted when it has not completed for this long. */
const STATUS_STALL_MS = 20000;

class Store extends EventEmitter {
	serverOnline = false;
	headsets: Headset[] = [];
	status = new Map<number, HeadsetStatus>();
	timers = new Map<number, TimerStatus>();
	levels = new Map<number, HeadsetLevels>();
	/** Headset the config pages act on (set by a status key press). */
	selectedId = 0;
	/** Page of the main page (0-based): 4 headsets per page. Saved in the plugin global settings. */
	mainPage = 0;
	/** Called after mainPage / selectedId changed (plugin.ts saves them in the global settings). */
	onNavChange: (() => void) | undefined;
	/** Busy flags so a key shows "..." while its request runs. */
	busy = new Set<string>();

	private timerIds = new Map<string, number>(); // action context -> headset id
	private started = false;
	private lastHeadsetsAt = 0;
	private statusTimer: NodeJS.Timeout | undefined;
	/** Last status poll as text, to emit "change" only when something moved. */
	private lastStatusSig = "";
	private lastStatusEmitAt = 0;
	private lastPollAt = Date.now();
	private timerTimer: NodeJS.Timeout | undefined;

	start(): void {
		if (this.started) return;
		this.started = true;
		void this.pollStatus();
		void this.pollTimers();
		setInterval(() => this.watchdog(), 5000);
	}

	/** Main page shown now, clamped to the headsets there are. */
	page(): number {
		return effectivePage(this.mainPage, this.headsets.length);
	}
	pages(): number {
		return pageCount(this.headsets.length);
	}
	/** Shows main page `p` and saves it. */
	setPage(p: number): void {
		this.mainPage = effectivePage(p, this.headsets.length);
		this.emit("change");
		this.onNavChange?.();
	}
	/** Selects headset `id` (config pages) and saves it. */
	select(id: number): void {
		this.selectedId = id;
		this.emit("change");
		this.onNavChange?.();
	}

	/** True when the headset answers (ping or ADB). */
	isOnline(id: number): boolean {
		const st = this.status.get(id);
		return !!st && (st.ping || st.adb);
	}

	/** Headset ids of a talk target: the group members, every headset for all, the headset itself. */
	targetIds(t: TalkTarget): number[] {
		if (t.type === "group") return this.voiceGroups.find((g) => g.id === t.id)?.headsetIds ?? [];
		if (t.type === "all") return this.headsets.map((h) => h.ID);
		return t.id > 0 ? [t.id] : [];
	}

	/** Group of a headset (0 when none: a headset is in one group at most). */
	groupOf(headsetId: number): number {
		return this.voiceGroups.find((g) => g.headsetIds.includes(headsetId))?.id ?? 0;
	}

	/** PLUGIN key: polls restarted, Talk page, groups, levels and the registry read again. */
	async reload(): Promise<void> {
		this.lastHeadsetsAt = 0;
		this.voiceGroupsAt = 0;
		this.voiceConfigAt = 0;
		this.talkAt = 0;
		this.myOperatorRoute = true;
		this.lastPollAt = Date.now();
		await this.pollStatus();
		void this.pollTimers();
		await Promise.all([this.fetchVoiceGroups(), this.fetchVoiceConfig(), this.fetchTalkPage(), this.fetchVoiceLevels(), this.fetchVoiceState()]);
		if (this.voiceIds.size > 0 && !this.voiceTimer && !this.voicePolling) void this.pollVoice();
		this.emit("change");
	}

	/** Forces an immediate refresh (after an action changed something). */
	refreshSoon(delayMs = 300): void {
		setTimeout(() => {
			this.lastHeadsetsAt = 0;
			void this.pollStatus(true);
		}, delayMs);
	}

	private async pollStatus(once = false): Promise<void> {
		if (!once && this.statusTimer) clearTimeout(this.statusTimer);
		let delay = 1500;
		try {
			if (Date.now() - this.lastHeadsetsAt > 10000 || this.headsets.length === 0) {
				const r = await get<Headset[]>("/api/headsets", 5000);
				if (r.ok && Array.isArray(r.data)) {
					this.headsets = r.data.map((h) => ({ ...h, ID: Number(h.ID) }));
					this.lastHeadsetsAt = Date.now();
				}
			}
			const s = await get<HeadsetStatus[]>("/api/headsets-status", 5000);
			if (s.ok && Array.isArray(s.data)) {
				this.status.clear();
				for (const h of s.data) this.status.set(Number(h.id), h);
				this.serverOnline = true;
			} else {
				this.serverOnline = false;
				delay = 3000;
			}
		} catch {
			this.serverOnline = false;
			delay = 3000;
		}
		if (!once) this.lastPollAt = Date.now();
		try {
			// Redraw every key only when the poll brought something new, or every
			// STATUS_HEARTBEAT_MS anyway: some keys refresh their own caches when drawn.
			const sig = `${this.serverOnline}|${this.lastHeadsetsAt}|${JSON.stringify([...this.status.values()])}`;
			if (sig !== this.lastStatusSig || once || Date.now() - this.lastStatusEmitAt >= STATUS_HEARTBEAT_MS) {
				this.lastStatusSig = sig;
				this.lastStatusEmitAt = Date.now();
				this.emit("change");
			}
		} catch (e) {
			// A key that throws while drawing must never stop the poll loop.
			streamDeck.logger.error(`status redraw failed: ${e}`);
		} finally {
			if (!once) this.statusTimer = setTimeout(() => void this.pollStatus(), delay);
		}
	}

	/** Restarts the status poll when it has not run for STATUS_STALL_MS (last line of defence). */
	private watchdog(): void {
		if (Date.now() - this.lastPollAt > STATUS_STALL_MS) {
			streamDeck.logger.warn("status poll stalled: restarting it");
			this.lastPollAt = Date.now();
			void this.pollStatus();
		}
	}

	private async pollTimers(): Promise<void> {
		if (this.timerTimer) clearTimeout(this.timerTimer);
		const ids = new Set(this.timerIds.values());
		let changed = false;
		if (this.serverOnline) {
			await Promise.all(
				[...ids].filter((id) => id > 0).map(async (id) => {
					const r = await get<TimerStatus & { ok: boolean }>(`/api/timer?id=${id}&action=status`, 3000);
					if (r.ok && r.data) {
						const prev = this.timers.get(id);
						const next: TimerStatus = { active: !!r.data.active, paused: !!r.data.paused, value: String(r.data.value ?? ""), minutes: r.data.minutes, seconds: r.data.seconds, mode: r.data.mode };
						if (!prev || prev.active !== next.active || prev.paused !== next.paused || prev.value !== next.value) changed = true;
						this.timers.set(id, next);
					}
				}),
			);
		}
		try {
			if (changed) this.emit("timers");
		} catch (e) {
			streamDeck.logger.error(`timer redraw failed: ${e}`);
		} finally {
			this.timerTimer = setTimeout(() => void this.pollTimers(), 1000);
		}
	}

	watchTimer(context: string, headsetId: number): void {
		this.timerIds.set(context, headsetId);
	}
	unwatchTimer(context: string): void {
		this.timerIds.delete(context);
	}
	async refreshTimer(id: number): Promise<void> {
		const r = await get<TimerStatus>(`/api/timer?id=${id}&action=status`, 3000);
		if (r.ok && r.data) {
			this.timers.set(id, { active: !!r.data.active, paused: !!r.data.paused, value: String(r.data.value ?? ""), minutes: r.data.minutes, seconds: r.data.seconds, mode: r.data.mode });
			this.emit("timers");
		}
	}

	// ---- push to talk: polled only while a Push to talk key is visible -------------------------
	/** Last /api/voice/state (undefined until read or when the route is missing). */
	voice: VoiceState | undefined;
	voiceGroups: VoiceGroup[] = [];
	/** latchMode of the VRHM push to talk settings (default mode of a key set to "default"). */
	voiceLatch = false;
	/** PTT.min_voice_volume_pct (GET /api/voice/config settings.minVoiceVolumePct). */
	minVoicePct: number | undefined;
	/** Talk pages known to the server (connected = polling now). */
	voiceRegistry: VoiceRegistryEntry[] = [];
	/**
	 * Operator name of THIS computer: the Talk page open on it (GET /api/voice/my-operator, matched by
	 * the caller's address). Without that route: the only connected Talk page, else ''.
	 */
	operator = "";
	/** State of the Talk page of `operator` (joined place, muted, call mode), null when no page reported. */
	talkPage: TalkPageState = null;
	/** Target of the Sound manager page (the selected headset when the page opens). */
	talkTarget: TalkTarget = { type: "headset", id: 0 };
	/** Index in voiceGroups of the group shown on the GROUP key of the Sound manager page. */
	groupIndex = 0;
	private myOperatorRoute = true;
	private talkAt = 0;
	private talkJson = "";
	private voiceIds = new Set<string>();
	private voiceTimer: NodeJS.Timeout | undefined;
	/** True while one pollVoice run is between its start and its re-arm: a key appearing then starts no second loop. */
	private voicePolling = false;
	private voiceGroupsAt = 0;
	private voiceConfigAt = 0;
	private voiceJson = "";

	watchVoice(context: string): void {
		this.voiceIds.add(context);
		if (!this.voiceTimer && !this.voicePolling) void this.pollVoice();
	}
	unwatchVoice(context: string): void {
		this.voiceIds.delete(context);
	}

	private async pollVoice(): Promise<void> {
		if (this.voicePolling) return;
		if (this.voiceTimer) clearTimeout(this.voiceTimer);
		this.voiceTimer = undefined;
		if (this.voiceIds.size === 0) return;
		this.voicePolling = true;
		try {
			await this.pollVoiceOnce();
		} finally {
			this.voicePolling = false;
		}
		if (this.voiceIds.size > 0 && !this.voiceTimer) this.voiceTimer = setTimeout(() => void this.pollVoice(), 1000);
	}
	private async pollVoiceOnce(): Promise<void> {
		let changed = false;
		if (this.serverOnline || this.voice === undefined) {
			changed = (await this.fetchVoiceState()) !== undefined && this.voiceJson !== this.lastEmittedVoice;
			if (Date.now() - this.voiceGroupsAt > 10000) {
				this.voiceGroupsAt = Date.now();
				if (await this.fetchVoiceGroups()) changed = true;
			}
			if (Date.now() - this.voiceConfigAt > 60000) {
				this.voiceConfigAt = Date.now();
				if (await this.fetchVoiceConfig()) changed = true;
			}
			if (Date.now() - this.talkAt > 1500) {
				this.talkAt = Date.now();
				if (await this.fetchTalkPage()) changed = true;
			}
		}
		if (changed) {
			this.lastEmittedVoice = this.voiceJson;
			this.emit("change");
		}
	}
	private lastEmittedVoice = "";

	/** Reads /api/voice/state now (also used to check that a remote key down made the operator talk). */
	async fetchVoiceState(): Promise<VoiceState | undefined> {
		const r = await get<any>("/api/voice/state", 3000);
		if (!r.ok || !r.data || !Array.isArray(r.data.operators)) {
			if (r.status === 0 || r.status >= 400) this.voice = undefined;
			return undefined;
		}
		const ops: VoiceOperator[] = r.data.operators.map((o: any) => ({
			operator: String(o.operator ?? ""),
			path: String(o.path ?? ""),
			targetType: String(o.targetType ?? ""),
			targetId: Number(o.targetId ?? 0),
			targetName: String(o.targetName ?? ""),
			headsetIds: Array.isArray(o.headsetIds) ? o.headsetIds.map(Number) : [],
			announce: o.announce === true,
			elapsedSec: Number(o.elapsedSec ?? 0),
		}));
		this.voice = { enabled: r.data.enabled !== false, operators: ops, maxTalkSec: Number(r.data.maxTalkSec ?? 600) };
		if (Array.isArray(r.data.registry)) {
			this.voiceRegistry = r.data.registry.map((e: any) => ({
				device: String(e.device ?? ""),
				name: String(e.name ?? ""),
				path: String(e.path ?? ""),
				connected: e.connected === true,
				active: e.active === true,
			}));
		}
		this.voiceJson = JSON.stringify(ops.map((o) => [o.path, o.targetType, o.targetId, o.headsetIds, o.announce])) + this.voice.enabled;
		return this.voice;
	}

	/** Reads /api/voice/groups. Returns true when the list changed. */
	async fetchVoiceGroups(): Promise<boolean> {
		const r = await get<any>("/api/voice/groups", 4000);
		if (!r.ok || !Array.isArray(r.data?.groups)) return false;
		const next: VoiceGroup[] = r.data.groups.map((g: any) => ({
			id: Number(g.id),
			name: String(g.name ?? ""),
			color: String(g.color ?? ""),
			headsetIds: Array.isArray(g.headsetIds) ? g.headsetIds.map(Number) : [],
		}));
		const changed = JSON.stringify(next) !== JSON.stringify(this.voiceGroups);
		this.voiceGroups = next;
		return changed;
	}

	/** Reads /api/voice/config (latch mode, minimum voice volume). Returns true when something changed. */
	async fetchVoiceConfig(): Promise<boolean> {
		const c = await get<any>("/api/voice/config", 4000);
		if (!c.ok || !c.data?.settings) return false;
		const s = c.data.settings;
		const min = Number(s.minVoiceVolumePct);
		const next = Number.isFinite(min) ? min : undefined;
		const changed = next !== this.minVoicePct || !!s.latchMode !== this.voiceLatch;
		this.voiceLatch = !!s.latchMode;
		this.minVoicePct = next;
		return changed;
	}

	/** Finds the operator of this computer, then reads what its Talk page does. Returns true when something changed. */
	async fetchTalkPage(): Promise<boolean> {
		let op = "";
		if (this.myOperatorRoute) {
			const r = await get<any>("/api/voice/my-operator", 3000);
			if (r.status === 404) this.myOperatorRoute = false;
			// A Talk page that stopped polling (closed) is not this computer's operator any more: the key shows NO TALK PAGE.
			else if (r.ok && r.data) op = r.data.connected === false ? "" : String(r.data.operator ?? "").trim();
		}
		if (!this.myOperatorRoute) {
			// Older server: only one connected Talk page can be told apart.
			const live = this.voiceRegistry.filter((e) => e.connected && e.name);
			const names = [...new Set(live.map((e) => e.path))];
			if (names.length === 1) op = live[0].name;
		}
		let page: TalkPageState = null;
		if (op) {
			const r = await get<any>(`/api/voice/remote-ptt?operator=${encodeURIComponent(op)}`, 3000);
			const s = r.ok ? r.data?.state : null;
			if (s && typeof s === "object") {
				const j = s.joined && typeof s.joined === "object" ? { type: String(s.joined.type ?? ""), id: Number(s.joined.id ?? 0) } : null;
				page = { joined: j, muted: s.muted === true, mode: s.mode === "phone" ? "phone" : "walkie", talking: s.talking === true };
			}
		}
		const json = JSON.stringify([op, page]);
		const changed = json !== this.talkJson;
		this.talkJson = json;
		this.operator = op;
		this.talkPage = page;
		return changed;
	}

	// ---- voice levels (LEVELS / ADVANCED pages) ------------------------------------------------
	/** Last GET /api/voice/levels (undefined until read). */
	voiceLevels: VoiceLevels | undefined;
	/** Target of the levels page: a group, all or a headset. */
	levelsTarget: TalkTarget = { type: "all", id: 0 };
	/** Page the BACK key of the levels page returns to. */
	levelsReturn = "";

	/** Reads /api/voice/levels. Returns true when it changed. */
	async fetchVoiceLevels(): Promise<boolean> {
		const r = await get<any>("/api/voice/levels", 8000);
		const lv = r.ok ? parseLevels(r.data) : null;
		if (!lv) return false;
		const before = JSON.stringify(this.voiceLevels ? [this.voiceLevels.speaker, this.voiceLevels.mic, [...this.voiceLevels.headsets], [...this.voiceLevels.groups]] : null);
		this.voiceLevels = lv;
		return before !== JSON.stringify([lv.speaker, lv.mic, [...lv.headsets], [...lv.groups]]);
	}

	/** Reads the Talk page state again a moment after a command (the page reports on its next poll). */
	refreshTalkSoon(): void {
		for (const ms of [700, 1600, 3000]) {
			setTimeout(async () => {
				if (await this.fetchTalkPage()) this.emit("change");
			}, ms);
		}
	}

	/** Target of the Sound manager page, with the selected headset filled in. */
	currentTarget(): TalkTarget {
		const t = this.talkTarget;
		if (t.type === "headset") return { type: "headset", id: t.id > 0 ? t.id : this.selectedId };
		return t;
	}

	/** Headset id of member number `slot` (1-based) of the current target: the group members, or every headset for all. 0 when none. */
	memberId(slot: number): number {
		if (!Number.isFinite(slot) || slot < 1) return 0;
		const t = this.currentTarget();
		let ids: number[];
		if (t.type === "group") ids = this.voiceGroups.find((g) => g.id === t.id)?.headsetIds ?? [];
		else if (t.type === "all") ids = this.headsets.map((h) => h.ID);
		else return 0;
		return ids[slot - 1] ?? 0;
	}

	/** Name shown for a talk target. */
	targetName(t: TalkTarget): string {
		if (t.type === "all") return "ALL";
		if (t.type === "group") return this.voiceGroups.find((g) => g.id === t.id)?.name ?? `Group ${t.id}`;
		return this.headsetById(t.id)?.Name ?? (t.id > 0 ? `#${t.id}` : "NO HEADSET");
	}

	headsetById(id: number): Headset | undefined {
		return this.headsets.find((h) => h.ID === id);
	}

	/**
	 * Target of a key: "selected" (config pages), "page:N" (column N of the main page shown now),
	 * "slot:N" (N-th headset in display order) or "id:N" (a fixed headset). Empty = fallback slot (column of the key + 1).
	 */
	resolveTarget(target: string | undefined, fallbackSlot: number): Headset | undefined {
		const t = (target ?? "").trim();
		if (t === "selected") return this.headsetById(this.selectedId);
		// page:N = column N (1..4) of the main page shown now (4 headsets per page).
		let m = /^page:(\d+)$/.exec(t);
		if (m) return this.headsets[pageSlot(this.mainPage, Number(m[1]), this.headsets.length) - 1];
		m = /^id:(\d+)$/.exec(t);
		if (m) return this.headsetById(Number(m[1]));
		m = /^slot:(\d+)$/.exec(t);
		const slot = m ? Number(m[1]) : fallbackSlot;
		return slot >= 1 ? this.headsets[slot - 1] : undefined;
	}

	/** Volume / brightness of a headset (ADB read, can take several seconds). */
	async loadLevels(h: Headset, force = false): Promise<HeadsetLevels | undefined> {
		const cur = this.levels.get(h.ID);
		if (cur && !force && Date.now() - cur.at < 60000) return cur;
		const r = await get<any>(`/api/headset-settings?name=${encodeURIComponent(displayName(h.Name))}`, 45000);
		if (r.data) {
			const lv: HeadsetLevels = {
				soundLevel: toNum(r.data.soundLevel),
				brightness: toNum(r.data.brightness),
				at: Date.now(),
				raw: r.data,
			};
			this.levels.set(h.ID, lv);
			this.emit("change");
			return lv;
		}
		return cur;
	}
}

function toNum(v: unknown): number | undefined {
	const n = typeof v === "number" ? v : parseInt(String(v ?? ""), 10);
	return Number.isFinite(n) ? n : undefined;
}

export const store = new Store();
store.setMaxListeners(100);
