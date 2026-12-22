// Push to talk key. Key down / up is sent to POST /api/voice/remote-ptt: the server queues it for
// the Talk page open under the chosen operator name, and THAT page (so that PC's browser
// microphone) talks, through the same press / release logic as its on-page buttons.
// The plugin never talks by itself, so it checks GET /api/voice/state after a key down: the
// operator must show up as talking, else the key shows an alert (no Talk page with that operator
// is connected, no microphone, push to talk disabled, server error...).
//   hold  : key down = talk, key up = stop (the key up is ALWAYS sent, even when the down failed)
//   latch : each press toggles (default from the VRHM push to talk setting latchMode)
// Operator: the key setting, else the operator of this computer (the Talk page open on it, store.operator).
// Target: all, a group, a headset, the selected headset or the Sound manager target; announce = only
// this operator is heard by the target.
// The key shows: red = this operator talks to this target, purple = another operator talks to
// (part of) this target, amber = this operator talks to something else or the key waits for the
// Talk page, grey = idle.

import { randomUUID } from "node:crypto";
import streamDeck, { action, type DidReceiveSettingsEvent, type KeyDownEvent, type KeyUpEvent, type SendToPluginEvent } from "@elgato/streamdeck";
import type { JsonValue } from "@elgato/utils";
import { post } from "../api";
import { KeyCtx, VrhmAction } from "../common";
import { C, ICONS, face } from "../render";
import { store, type VoiceOperator } from "../store";

/**
 * announce (legacy): announcement to all. selected = the selected headset (headset page TALK key).
 * current = the target picked on the Sound manager page (headset, group or all).
 * member = headset number `slot` of that target (group members, or every headset for all): talk to it only.
 */
type TargetType = "all" | "group" | "headset" | "announce" | "selected" | "current" | "member";
type Mode = "default" | "hold" | "latch";
/** operator empty = the operator of this computer (store.operator). announce = only this operator is heard. */
type Settings = { targetType?: TargetType; targetId?: string; operator?: string; mode?: Mode; announce?: boolean; slot?: number | string };
type Target = { type: "all" | "group" | "headset"; id: number; announce: boolean };
type Cfg = { operator: string; path: string; target: Target };
/** One key press = one lease: holdId names it, cfg is the target and operator it started with (settings edits do not change it). */
type Local = { mode: "hold" | "latch"; held: boolean; active: boolean; pending: boolean; downAt: number; holdId: string; cfg?: Cfg; beat?: NodeJS.Timeout };

/** The Talk page needs a moment (SSE nudge, microphone, Companion calls) before the state shows the talk. */
const ACK_FIRST_MS = 1000;
const ACK_EVERY_MS = 500;
const ACK_GIVE_UP_MS = 4500;
const BEAT_MS = 1500; // heartbeat of a held key: the Talk page drops the talk about 5 s after the last one
const UP_RETRY_MS = 400;
const UP_RETRY_MAX_MS = 2000;
const UP_RETRY_TOTAL_MS = 30000; // the lease of the Talk page covers what is left
const CALL_TIMEOUT_MS = 3000;

/** Same rule as ConvertTo-VoiceOperatorPath (modules\voice_ptt.ps1) and the Talk page. */
export function operatorPath(name: string): string {
	let s = String(name ?? "");
	try {
		s = s.normalize("NFD").replace(/[\u0300-\u036f]/g, "");
	} catch {
		/* keep s */
	}
	s = s.toLowerCase().replace(/[^a-z0-9-]+/g, "-").replace(/-{2,}/g, "-").replace(/^-+|-+$/g, "");
	if (s.length > 32) s = s.substring(0, 32).replace(/^-+|-+$/g, "");
	if (!s) s = "operator";
	return "ptt/op-" + s;
}

function sleep(ms: number): Promise<void> {
	return new Promise((r) => setTimeout(r, ms));
}

@action({ UUID: "com.lyonesport.vrhm.ptt" })
export class PttAction extends VrhmAction<Settings> {
	private local = new Map<string, Local>();
	private chains = new Map<string, Promise<unknown>>();

	// ---- settings -------------------------------------------------------------------------
	private target(s: Settings): Target | undefined {
		const announce = s.announce === true || s.targetType === "announce";
		const tt = s.targetType ?? "all";
		if (tt === "selected") return store.selectedId > 0 ? { type: "headset", id: store.selectedId, announce } : undefined;
		if (tt === "member") {
			const id = store.memberId(Math.round(Number(s.slot)));
			return id > 0 ? { type: "headset", id, announce } : undefined;
		}
		if (tt === "current") {
			const c = store.currentTarget();
			return c.type === "all" || c.id > 0 ? { type: c.type, id: c.type === "all" ? 0 : c.id, announce } : undefined;
		}
		if (tt !== "group" && tt !== "headset") return { type: "all", id: 0, announce };
		const id = parseInt(String(s.targetId ?? ""), 10);
		return id > 0 ? { type: tt, id, announce } : undefined;
	}

	private operator(s: Settings): string {
		return (s.operator ?? "").trim() || store.operator;
	}

	private cfg(s: Settings): Cfg | undefined {
		const operator = this.operator(s);
		const target = this.target(s);
		if (!operator || !target) return undefined;
		return { operator, path: operatorPath(operator), target };
	}

	private mode(s: Settings): "hold" | "latch" {
		if (s.mode === "hold" || s.mode === "latch") return s.mode;
		return store.voiceLatch ? "latch" : "hold";
	}

	private loc(id: string): Local {
		let l = this.local.get(id);
		if (!l) {
			l = { mode: "hold", held: false, active: false, pending: false, downAt: 0, holdId: "" };
			this.local.set(id, l);
		}
		return l;
	}

	// ---- state of the key -----------------------------------------------------------------
	private label(t: Target): string {
		return store.targetName(t);
	}

	private sameTarget(o: VoiceOperator, t: Target): boolean {
		if (o.announce !== t.announce) return false;
		return o.targetType === t.type && (t.type === "all" || o.targetId === t.id);
	}

	/** Another operator talks to all, to this target or to at least one headset of it. */
	private overlaps(o: VoiceOperator, t: Target): boolean {
		if (t.type === "all" || t.announce || o.announce || o.targetType === "all" || this.sameTarget(o, t)) return true;
		const ids = t.type === "headset" ? [t.id] : (store.voiceGroups.find((g) => g.id === t.id)?.headsetIds ?? []);
		return o.headsetIds.some((h) => ids.includes(h));
	}

	private mine(c: Cfg): VoiceOperator | undefined {
		return store.voice?.operators.find((o) => o.path === c.path);
	}

	private isTalking(c: Cfg): boolean {
		const m = this.mine(c);
		return !!m && this.sameTarget(m, c.target);
	}

	protected override appeared(k: KeyCtx<Settings>): void {
		store.watchVoice(k.action.id);
		void store.fetchVoiceGroups();
	}

	protected override disappeared(id: string): void {
		store.unwatchVoice(id);
		const l = this.local.get(id);
		if (l && l.holdId) this.endHold(id, l); // a key that leaves the screen while held must release the talk
		this.local.delete(id);
		setTimeout(() => this.chains.delete(id), UP_RETRY_TOTAL_MS + 5000);
	}

	protected draw(k: KeyCtx<Settings>): Promise<void> {
		if (!store.serverOnline) return this.paint(k, face({ bg: C.server, top: "PTT", main: "OFFLINE", mainColor: C.dim }));
		const word = k.settings.announce === true || k.settings.targetType === "announce" ? "ANNOUNCE" : "TALK";
		if (k.settings.targetType === "member" && !this.target(k.settings)) return this.paint(k, face({ bg: C.server }));
		if (!this.operator(k.settings)) return this.paint(k, face({ bg: C.server, top: word, icon: ICONS.mic, main: "NO TALK PAGE", mainColor: C.dim }));
		const c = this.cfg(k.settings);
		const member = k.settings.targetType === "member";
		if (!c && member) return this.paint(k, face({ bg: C.server }));
		if (!c) return this.paint(k, face({ bg: C.server, top: word, main: k.settings.targetType === "selected" || k.settings.targetType === "current" ? "NO TARGET" : "SET UP", mainColor: C.dim }));
		const name = this.label(c.target);
		const top = member ? undefined : (c.target.announce ? "ANN. " : "") + name;
		if (store.voice && !store.voice.enabled) return this.paint(k, face({ bg: C.server, top, icon: ICONS.mic, main: "DISABLED", mainColor: C.dim }));
		const l = this.local.get(k.action.id);
		const m = this.mine(c);
		if (m && this.sameTarget(m, c.target)) {
			return this.paint(k, face({ bg: C.rec, top, icon: ICONS.mic, main: member ? name : "TALKING", border: "#ffffff" }));
		}
		if (l?.pending) return this.paint(k, face({ bg: C.warn, top, icon: ICONS.mic, main: "...", bottom: c.operator }));
		if (m) return this.paint(k, face({ bg: C.warn, top, icon: ICONS.mic, main: "ELSEWHERE", bottom: m.targetName || c.operator }));
		const other = store.voice?.operators.find((o) => o.path !== c.path && this.overlaps(o, c.target));
		if (other) return this.paint(k, face({ bg: C.starting, top, icon: ICONS.mic, main: "BUSY", bottom: other.operator }));
		return this.paint(k, face({ bg: C.idle, top, icon: ICONS.mic, main: member ? name : word }));
	}

	protected async press(): Promise<void> {
		// Key down / up are handled separately below.
	}

	// ---- server calls ---------------------------------------------------------------------
	private wire(t: Target) {
		return t.announce ? { type: t.type, id: t.id, announce: true } : { type: t.type, id: t.id };
	}

	/** Key down / up requests of one key are sent one after the other, so the up never overtakes the down. */
	private send(id: string, c: Cfg, act: "down" | "up", holdId: string) {
		const prev = this.chains.get(id) ?? Promise.resolve();
		const body = { operator: c.operator, action: act, holdId, target: this.wire(c.target) };
		const next = prev.then(() => post("/api/voice/remote-ptt", body, CALL_TIMEOUT_MS));
		this.chains.set(
			id,
			next.catch(() => undefined),
		);
		return next;
	}

	/** Sends the release and keeps retrying in the background (backoff to 2 s, 30 s at most): an open microphone is worse than a late request. */
	private async sendUp(id: string, c: Cfg, holdId: string): Promise<boolean> {
		const started = Date.now();
		let delay = UP_RETRY_MS;
		for (;;) {
			const r = await this.send(id, c, "up", holdId);
			if (r.ok) return true;
			if ((r.status >= 400 && r.status < 500) || Date.now() - started >= UP_RETRY_TOTAL_MS) break;
			await sleep(delay);
			delay = Math.min(UP_RETRY_MAX_MS, Math.round(delay * 1.5));
		}
		streamDeck.logger.warn(`ptt: key up not delivered for ${c.operator}`);
		return false;
	}

	/** Heartbeat of the lease while the key is held (not chained: it must never wait behind a slow request). */
	private startBeat(l: Local): void {
		this.stopBeat(l);
		const c = l.cfg;
		const holdId = l.holdId;
		if (!c || !holdId) return;
		l.beat = setInterval(() => {
			void post("/api/voice/remote-ptt", { operator: c.operator, action: "hold", holdId, target: this.wire(c.target) }, CALL_TIMEOUT_MS);
		}, BEAT_MS);
	}

	private stopBeat(l: Local): void {
		if (l.beat) clearInterval(l.beat);
		l.beat = undefined;
	}

	/** Ends the lease of a key: stops the heartbeat and sends the up of ITS holdId with the cfg it started with. */
	private endHold(id: string, l: Local): void {
		this.stopBeat(l);
		const c = l.cfg;
		const holdId = l.holdId;
		l.active = false;
		l.held = false;
		l.pending = false;
		l.holdId = "";
		if (c && holdId) void this.sendUp(id, c, holdId);
	}

	// ---- keys -----------------------------------------------------------------------------
	override onKeyDown(ev: KeyDownEvent<Settings>): void {
		const k = this.keys.get(ev.action.id);
		if (!k) return;
		k.settings = ev.payload.settings;
		void this.down(k);
	}

	override async onKeyUp(ev: KeyUpEvent<Settings>): Promise<void> {
		const k = this.keys.get(ev.action.id);
		if (!k) return;
		const id = k.action.id;
		const l = this.loc(id);
		if (l.mode === "latch") return; // latch: only the next key down stops
		this.endHold(id, l); // always, even when the down failed or was never acknowledged
		void this.safeDraw(k);
	}

	private async down(k: KeyCtx<Settings>): Promise<void> {
		const id = k.action.id;
		const c = this.cfg(k.settings);
		if (!c) {
			if (!store.serverOnline) this.fail(k, "OFFLINE");
			else if (!this.operator(k.settings)) this.fail(k, "NO TALK PAGE");
			else this.fail(k, "NO TARGET");
			return;
		}
		const l = this.loc(id);
		const mode = this.mode(k.settings);
		l.mode = mode;
		if (mode === "latch" && l.active && l.cfg) {
			const fresh = Date.now() - l.downAt < ACK_GIVE_UP_MS;
			const talking = this.isTalking(l.cfg);
			this.endHold(id, l);
			void this.safeDraw(k);
			if (talking || fresh) return; // this press stops the talk
			// stale latch (the page already dropped it): this press starts a new one
		}
		l.holdId = randomUUID();
		l.cfg = c;
		l.held = mode === "hold";
		l.active = true;
		l.pending = true;
		l.downAt = Date.now();
		const hid = l.holdId;
		void this.safeDraw(k);
		const r = await this.send(id, c, "down", hid);
		if (l.holdId !== hid) return; // already released meanwhile (its up was sent by endHold)
		if (!r.ok) {
			// A hold keeps its holdId so onKeyUp still sends the up; a latch ends here (a lost answer may have queued the down).
			l.pending = false;
			l.active = false;
			if (mode === "latch") this.endHold(id, l);
			this.fail(k, "NO ANSWER", `remote down: ${r.error}`);
			return;
		}
		this.startBeat(l);
		void this.ack(k, c, l, hid);
	}

	/** Waits for the state to show this operator talking to this target; alert when it never does. */
	private async ack(k: KeyCtx<Settings>, c: Cfg, l: Local, hid: string): Promise<void> {
		const started = Date.now();
		await sleep(ACK_FIRST_MS);
		for (;;) {
			if (l.holdId !== hid) return; // released or replaced since
			await store.fetchVoiceState();
			if (l.holdId !== hid) return;
			if (this.isTalking(c)) {
				l.pending = false;
				void this.safeDraw(k);
				await k.action.showOk();
				return;
			}
			if (Date.now() - started >= ACK_GIVE_UP_MS) break;
			await sleep(ACK_EVERY_MS);
		}
		l.pending = false;
		this.fail(k, "NO ANSWER", "the Talk page did not start talking");
		if (l.mode === "latch") this.endHold(k.action.id, l); // cancel the queued down so the page does not start late behind an alert
	}
	// ---- property inspector pickers -------------------------------------------------------
	override async onDidReceiveSettings(ev: DidReceiveSettingsEvent<Settings>): Promise<void> {
		const before = this.keys.get(ev.action.id)?.settings.targetType;
		await super.onDidReceiveSettings(ev);
		if (before !== ev.payload.settings.targetType) await this.sendTargets(ev.payload.settings.targetType);
	}

	override async onSendToPlugin(ev: SendToPluginEvent<JsonValue, Settings>): Promise<void> {
		const p = ev.payload as any;
		if (p && typeof p === "object" && p.event === "getPttTargets") {
			const s = (await ev.action.getSettings()) as Settings;
			await this.sendTargets(s.targetType);
			return;
		}
		await super.onSendToPlugin(ev);
	}

	private async sendTargets(type: TargetType | undefined): Promise<void> {
		const items: { label: string; value: string }[] = [];
		if (type === "group") {
			await store.fetchVoiceGroups();
			for (const g of store.voiceGroups) items.push({ value: String(g.id), label: `${g.name} (${g.headsetIds.length})` });
			if (items.length === 0) items.push({ value: "", label: "No group yet (create them on the Talk page)" });
		} else if (type === "headset") {
			for (const h of store.headsets) items.push({ value: String(h.ID), label: `${h.Name} (#${h.ID})` });
			if (items.length === 0) items.push({ value: "", label: "No headset" });
		} else if (type === "selected" || type === "current" || type === "member") {
			items.push({ value: "", label: type === "selected" ? "Follows the selected headset" : type === "member" ? "Headset number (slot) of the Sound manager target" : "Follows the Sound manager target" });
		} else {
			items.push({ value: "0", label: "All headsets" });
		}
		await streamDeck.ui.sendToPropertyInspector({ event: "getPttTargets", items });
	}
}
