// Talk keys. Every key that acts is a command to the VRHM Talk page open on THIS computer
// (POST /api/voice/remote-ptt, operator found by GET /api/voice/my-operator), so the deck does exactly
// what the page's own buttons do, and shows the page's real state (GET /api/voice/remote-ptt).
// Pages:
//   vrhm-groups : one key per Talk group in the app's order and colour, then ALL; press = call page.
//   vrhm-talk   : call page of a group or of all: target, its headsets (view only), JOIN, MUTE,
//                 TALK and ANNOUNCE (Push to talk keys, hold), LEVELS.
//   vrhm-sound  : the same for one headset (SOUND on the headset page), ADVANCED instead of LEVELS.
//   vrhm-levels : voice (speaker), mic and sound (headset volume) of the group, all or the headset.
// The `key` setting picks what a key does:
//   group (slot)  : group number `slot` of the groups page; ALL right after the last group; black past it.
//   target        : name of the call page target, in its colour, with how many headsets are online.
//   member (slot) : headset number `slot` of the target, green online / grey offline (view only).
//   levels        : opens the levels page of the target (LEVELS for a group or all, ADVANCED for a headset).
//   join / mute   : join or leave the call of the target / mute or unmute the microphone.
//   levelDown / levelValue / levelUp (kind voice | mic | sound): one row of the levels page.
// A press that does nothing shows why for 3 s: NO TALK PAGE, NOT IN CALL, OFFLINE, NO ANSWER, NO TARGET.
// Former keys (STOP ALL, walkie / phone, add to group, minimum voice) are drawn black and do nothing.

import { randomUUID } from "node:crypto";
import streamDeck, { action } from "@elgato/streamdeck";
import { displayName, post } from "../api";
import { EMPTY, KeyCtx, PROFILES, VrhmAction, switchTo } from "../common";
import { LEVEL_MAX, effectiveLevel, groupColor, groupSlot, parseLevels, stepLevel, textOn } from "../nav-math";
import { C, ICONS, face } from "../render";
import { store, type TalkTarget } from "../store";

type Key = "group" | "target" | "member" | "levels" | "join" | "mute" | "levelDown" | "levelValue" | "levelUp";
type Kind = "voice" | "mic" | "sound";
type Settings = { key?: string; slot?: number | string; kind?: Kind; step?: number | string };

const KEYS: Key[] = ["group", "target", "member", "levels", "join", "mute", "levelDown", "levelValue", "levelUp"];
/** Grey of the ALL key and of the all target. */
const ALL_COLOR = "#5f6368";
/** How long a join / leave / mute waits for the Talk page to report the change. */
const CONFIRM_MS = 3500;

function sameTarget(a: { type: string; id: number } | null | undefined, b: TalkTarget): boolean {
	if (!a) return false;
	return a.type === b.type && (b.type === "all" || Number(a.id) === b.id);
}

function sleep(ms: number): Promise<void> {
	return new Promise((r) => setTimeout(r, ms));
}

/** Colour of a talk target: the group's colour in the app, grey for all, green for a headset. */
export function targetColor(t: TalkTarget): string {
	if (t.type === "group") return groupColor(store.voiceGroups.find((g) => g.id === t.id)?.color, C.live);
	if (t.type === "all") return ALL_COLOR;
	return C.ok;
}

/** "n/m online" of a target ("n online" for all). */
function onlineText(t: TalkTarget): string {
	const ids = store.targetIds(t);
	const n = ids.filter((id) => store.isOnline(id)).length;
	if (t.type === "all") return `${n} online`;
	if (t.type === "headset") return n > 0 ? "online" : "offline";
	return `${n}/${ids.length} online`;
}

@action({ UUID: "com.lyonesport.vrhm.sound" })
export class SoundAction extends VrhmAction<Settings> {
	private key(k: KeyCtx<Settings>): Key | undefined {
		const v = k.settings.key as Key | undefined;
		return v && KEYS.includes(v) ? v : undefined;
	}

	private slot(k: KeyCtx<Settings>): number {
		const n = Math.round(Number(k.settings.slot));
		return Number.isFinite(n) ? n : 0;
	}

	private kind(k: KeyCtx<Settings>): Kind {
		const v = k.settings.kind;
		return v === "mic" || v === "sound" ? v : "voice";
	}

	private step(k: KeyCtx<Settings>): number {
		const s = Number(k.settings.step);
		return Number.isFinite(s) && s > 0 && s <= 100 ? Math.round(s) : 10;
	}

	protected override appeared(k: KeyCtx<Settings>): void {
		store.watchVoice(k.action.id);
		void store.fetchVoiceGroups().then((c) => c && store.emit("change"));
		const key = this.key(k);
		if (key === "levelValue") {
			void store.fetchVoiceLevels().then((c) => c && store.emit("change"));
			if (this.kind(k) === "sound") for (const h of this.soundHeadsets()) void store.loadLevels(h);
		}
	}

	protected override disappeared(id: string): void {
		store.unwatchVoice(id);
	}

	// ---- drawing --------------------------------------------------------------------------
	protected draw(k: KeyCtx<Settings>): Promise<void> {
		const key = this.key(k);
		if (!key) return this.paint(k, EMPTY);
		if (!store.serverOnline) return this.paint(k, face({ bg: C.server, main: "OFFLINE", mainColor: C.dim }));
		const busy = store.busy.has(k.action.id);
		const cur = store.currentTarget();
		const page = store.talkPage;
		const noPage = !store.operator || !page;
		switch (key) {
			case "group": {
				const s = groupSlot(store.voiceGroups, this.slot(k));
				if (s.kind === "none") return this.paint(k, EMPTY);
				const t: TalkTarget = s.kind === "all" ? { type: "all", id: 0 } : { type: "group", id: s.group.id };
				const bg = targetColor(t);
				const fg = textOn(bg);
				const inCall = sameTarget(page?.joined, t);
				return this.paint(
					k,
					face({ bg, main: s.kind === "all" ? "ALL" : s.group.name, mainColor: fg, bottom: onlineText(t), textColor: fg, border: inCall ? "#ffffff" : undefined }),
				);
			}
			case "target": {
				if (cur.type !== "all" && cur.id <= 0) return this.paint(k, face({ bg: C.server, main: "NO TARGET", mainColor: C.dim }));
				const bg = targetColor(cur);
				const fg = textOn(bg);
				return this.paint(k, face({ bg, main: store.targetName(cur), mainColor: fg, bottom: onlineText(cur), textColor: fg }));
			}
			case "member": {
				const id = store.targetIds(cur)[this.slot(k) - 1] ?? 0;
				const h = id > 0 ? store.headsetById(id) : undefined;
				if (!h) return this.paint(k, EMPTY);
				const on = store.isOnline(id);
				return this.paint(k, face({ bg: on ? C.ok : C.offline, main: h.Name, mainColor: on ? C.text : C.dim, bottom: on ? "online" : "offline", textColor: on ? C.text : C.dim }));
			}
			case "levels": {
				if (cur.type === "headset") return this.paint(k, face({ bg: C.idle, icon: ICONS.sound, main: "ADVANCED", bottom: "sound >" }));
				return this.paint(k, face({ bg: C.idle, icon: ICONS.sound, main: "LEVELS", bottom: "voice · mic · sound >" }));
			}
			case "join": {
				if (noPage) return this.noPage(k);
				if (sameTarget(page!.joined, cur)) return this.paint(k, face({ bg: C.ok, icon: ICONS.phone, main: busy ? "..." : "IN CALL", bottom: "press = leave" }));
				// amber: already in another call, a press switches to this one
				if (page!.joined) return this.paint(k, face({ bg: C.warn, icon: ICONS.phone, main: busy ? "..." : "JOIN", bottom: "switch call" }));
				return this.paint(k, face({ bg: C.idle, icon: ICONS.phone, main: busy ? "..." : "JOIN", bottom: cur.type === "headset" ? "call" : "group call" }));
			}
			case "mute": {
				if (noPage) return this.noPage(k);
				if (!page!.joined) return this.paint(k, face({ bg: C.server, icon: ICONS.mic, main: "MUTE", mainColor: C.dim, bottom: "no call", textColor: C.dim }));
				if (page!.muted) return this.paint(k, face({ bg: C.rec, icon: ICONS.micOff, main: busy ? "..." : "MUTED", bottom: "press = unmute" }));
				return this.paint(k, face({ bg: C.idle, icon: ICONS.mic, main: busy ? "..." : "MUTE", bottom: "mic on" }));
			}
			case "levelDown":
			case "levelUp": {
				const up = key === "levelUp";
				const kind = this.kind(k);
				const icon = kind === "mic" ? ICONS.mic : up ? ICONS.volUp : ICONS.volDown;
				const word = kind === "voice" ? "VOICE" : kind === "mic" ? "MIC" : "SOUND";
				return this.paint(k, face({ bg: C.idle, icon, main: `${word} ${up ? "+" : "-"}`, bottom: busy ? "..." : `${up ? "+" : "-"}${this.step(k)}` }));
			}
			case "levelValue": {
				const t = store.levelsTarget;
				const kind = this.kind(k);
				const v = this.levelOf(t, kind);
				const bg = targetColor(t);
				const fg = textOn(bg);
				const word = kind === "voice" ? "VOICE" : kind === "mic" ? "MIC" : "SOUND";
				return this.paint(k, face({ bg, top: word, main: v === undefined ? "--" : `${v}%`, mainColor: fg, bottom: store.targetName(t), textColor: fg }));
			}
		}
		return Promise.resolve();
	}

	private noPage(k: KeyCtx<Settings>): Promise<void> {
		return this.paint(k, face({ bg: C.server, icon: ICONS.alert, main: "NO TALK PAGE", mainColor: C.dim }));
	}

	// ---- levels ---------------------------------------------------------------------------
	/** Headsets whose volume the SOUND row shows and changes. */
	private soundHeadsets() {
		return store
			.targetIds(store.levelsTarget)
			.map((id) => store.headsetById(id))
			.filter((h): h is NonNullable<typeof h> => !!h);
	}

	/** Value shown on a levels row: voice / mic as the server applies it; sound = headset volume (average of a group). */
	private levelOf(t: TalkTarget, kind: Kind): number | undefined {
		if (kind !== "sound") {
			const lv = store.voiceLevels;
			if (!lv) return undefined;
			return effectiveLevel(lv, kind === "voice" ? "speaker" : "mic", t, t.type === "headset" ? store.groupOf(t.id) : 0);
		}
		const vals = this.soundHeadsets()
			.map((h) => store.levels.get(h.ID)?.soundLevel)
			.filter((v): v is number => v !== undefined);
		if (vals.length === 0) return undefined;
		return Math.round(vals.reduce((a, b) => a + b, 0) / vals.length);
	}

	private async changeVoice(t: TalkTarget, kind: "speaker" | "mic", delta: number): Promise<string> {
		if (!store.voiceLevels) await store.fetchVoiceLevels();
		const lv = store.voiceLevels;
		if (!lv) return "NO ANSWER";
		const cur = effectiveLevel(lv, kind, t, t.type === "headset" ? store.groupOf(t.id) : 0);
		const next = stepLevel(cur, delta, LEVEL_MAX[kind]);
		if (next === cur) return "";
		const body: any = { kind, value: next, headsetId: t.type === "headset" ? t.id : 0 };
		if (t.type === "group") body.groupId = t.id;
		const r = await post<any>("/api/voice/levels", body, 15000);
		const parsed = parseLevels(r.data);
		if (parsed) store.voiceLevels = parsed;
		store.emit("change");
		if (!r.ok) {
			streamDeck.logger.warn(`${kind} level save failed: ${r.error}`);
			return r.status === 403 ? "NOT ALLOWED" : "NO ANSWER";
		}
		return "";
	}

	private async changeSound(delta: number): Promise<string> {
		const hs = this.soundHeadsets();
		if (hs.length === 0) return "NO TARGET";
		const results = await Promise.all(
			hs.map(async (h) => {
				const lv = await store.loadLevels(h);
				const cur = lv?.soundLevel;
				if (cur === undefined) return store.isOnline(h.ID) ? false : true; // an offline headset is skipped
				const next = stepLevel(cur, delta, 100);
				if (next === cur) return true;
				const r = await post("/api/headset-settings/apply", { name: displayName(h.Name), settings: { soundLevel: next } }, 30000);
				if (r.ok) {
					const now = store.levels.get(h.ID) ?? { at: Date.now() };
					now.soundLevel = next;
					store.levels.set(h.ID, now);
				} else streamDeck.logger.warn(`sound level of ${h.Name} failed: ${r.error}`);
				return r.ok;
			}),
		);
		store.emit("change");
		return results.every(Boolean) ? "" : "NO ANSWER";
	}

	// ---- presses --------------------------------------------------------------------------
	protected async press(k: KeyCtx<Settings>): Promise<void> {
		const key = this.key(k);
		if (!key || key === "member" || key === "levelValue") return;
		if (!store.serverOnline) return this.fail(k, "OFFLINE");
		const cur = store.currentTarget();
		const page = store.talkPage;
		switch (key) {
			case "group": {
				const s = groupSlot(store.voiceGroups, this.slot(k));
				if (s.kind === "none") return;
				store.talkTarget = s.kind === "all" ? { type: "all", id: 0 } : { type: "group", id: s.group.id };
				store.emit("change");
				return switchTo(k.action, PROFILES.talk);
			}
			case "target":
				void store.fetchVoiceGroups().then((c) => c && store.emit("change"));
				store.refreshTalkSoon();
				return;
			case "levels":
				if (cur.type !== "all" && cur.id <= 0) return this.fail(k, "NO TARGET");
				store.levelsTarget = cur;
				store.levelsReturn = cur.type === "headset" ? PROFILES.sound : PROFILES.talk;
				store.emit("change");
				void store.fetchVoiceLevels().then((c) => c && store.emit("change"));
				return switchTo(k.action, PROFILES.levels);
			case "join": {
				if (!store.operator || !page) return this.fail(k, "NO TALK PAGE");
				if (cur.type !== "all" && cur.id <= 0) return this.fail(k, "NO TARGET");
				const leave = sameTarget(page.joined, cur);
				await this.command(k, leave ? "leave" : "join", leave ? undefined : cur, () =>
					leave ? !sameTarget(store.talkPage?.joined, cur) : sameTarget(store.talkPage?.joined, cur),
				);
				return;
			}
			case "mute": {
				if (!store.operator || !page) return this.fail(k, "NO TALK PAGE");
				if (!page.joined) return this.fail(k, "NOT IN CALL");
				const want = !page.muted;
				await this.command(k, want ? "mute" : "unmute", undefined, () => store.talkPage?.muted === want);
				return;
			}
			case "levelDown":
			case "levelUp": {
				if (store.busy.has(k.action.id)) return;
				const delta = (key === "levelUp" ? 1 : -1) * this.step(k);
				const kind = this.kind(k);
				store.busy.add(k.action.id);
				void this.safeDraw(k);
				let err = "";
				try {
					err = kind === "sound" ? await this.changeSound(delta) : await this.changeVoice(store.levelsTarget, kind === "voice" ? "speaker" : "mic", delta);
				} finally {
					store.busy.delete(k.action.id);
				}
				if (err) this.fail(k, err);
				else void this.safeDraw(k);
				return;
			}
		}
	}

	/**
	 * Sends one command to the Talk page of this computer, then waits until the page reports it done
	 * (`done` true). NO ANSWER when the server refuses it or the page never confirms.
	 */
	private async command(k: KeyCtx<Settings>, act: "join" | "leave" | "mute" | "unmute", target: TalkTarget | undefined, done: () => boolean): Promise<void> {
		if (store.busy.has(k.action.id)) return;
		store.busy.add(k.action.id);
		void this.safeDraw(k);
		let ok = false;
		let why = "";
		try {
			const body: any = { operator: store.operator, action: act, holdId: randomUUID() };
			if (target) body.target = { type: target.type, id: target.type === "all" ? 0 : target.id };
			const r = await post("/api/voice/remote-ptt", body, 4000);
			if (!r.ok) why = `remote ${act}: ${r.error}`;
			else {
				const started = Date.now();
				await sleep(500);
				for (;;) {
					await store.fetchTalkPage();
					if (done()) {
						ok = true;
						break;
					}
					if (Date.now() - started >= CONFIRM_MS) {
						why = `Talk page did not confirm ${act}`;
						break;
					}
					await sleep(500);
				}
			}
		} finally {
			store.busy.delete(k.action.id);
			store.emit("change");
		}
		if (ok) await k.action.showOk();
		else this.fail(k, "NO ANSWER", why);
	}
}
