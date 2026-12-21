// Sound manager keys. Three small pages instead of one busy one:
//   vrhm-sound  (opened by SOUND on the headset page): target = that headset.
//   vrhm-groups : one key per voice group ("group" key, `slot` setting); press = talk page of it.
//   vrhm-talk   : the talk page of a group or of all headsets (store.talkTarget).
// One action, the `key` setting picks what it does:
//   groups / all : open the groups page / the talk page of all headsets.
//   group        : voice group number `slot` (1-based) on the groups page; empty when none.
//   back         : back to the Sound page (target = the selected headset again).
//   groupAdd     : talk page of a group only: adds / removes the selected headset in that group.
//   voiceDown / voiceUp : Sound page: minimum voice volume of every headset
//                  (config PTT.min_voice_volume_pct).
//   mode / join / mute : walkie-talkie <-> phone, join / leave the call of the target, mute.
//   stopAll      : emergency stop of every talk.
// Talk / Announce are Push to talk keys (targetType "current"); the talk page also shows the headsets
// of the target as Push to talk keys (targetType "member", latch: one press talks to that headset
// only, another press stops).
// mode / join / mute go through POST /api/voice/remote-ptt to the Talk page of THIS computer
// (store.operator), which reports back what it does (store.talkPage). Faces stay short: one word,
// the colour gives the state; a key with nothing to do is drawn empty.

import { randomUUID } from "node:crypto";
import streamDeck, { action } from "@elgato/streamdeck";
import { get, post } from "../api";
import { KeyCtx, PROFILES, VrhmAction, switchTo } from "../common";
import { C, ICONS, face } from "../render";
import { store, type TalkTarget } from "../store";

type Key = "groups" | "all" | "group" | "back" | "groupAdd" | "voiceDown" | "voiceUp" | "mode" | "join" | "mute" | "stopAll";
type Settings = { key?: Key; slot?: number | string; step?: number | string };

const KEYS: Key[] = ["groups", "all", "group", "back", "groupAdd", "voiceDown", "voiceUp", "mode", "join", "mute", "stopAll"];
const EMPTY = face({ bg: C.server });

function sameTarget(a: { type: string; id: number } | null | undefined, b: TalkTarget): boolean {
	if (!a) return false;
	return a.type === b.type && (b.type === "all" || Number(a.id) === b.id);
}

@action({ UUID: "com.lyonesport.vrhm.sound" })
export class SoundAction extends VrhmAction<Settings> {
	private key(k: KeyCtx<Settings>): Key {
		const v = k.settings.key;
		return v && KEYS.includes(v) ? v : "join";
	}

	private step(k: KeyCtx<Settings>): number {
		const s = Number(k.settings.step);
		return Number.isFinite(s) && s > 0 && s <= 100 ? Math.round(s) : 10;
	}

	private slotGroup(k: KeyCtx<Settings>) {
		const n = Math.round(Number(k.settings.slot));
		return Number.isFinite(n) && n >= 1 ? store.voiceGroups[n - 1] : undefined;
	}

	private targetGroup() {
		const t = store.currentTarget();
		return t.type === "group" ? store.voiceGroups.find((g) => g.id === t.id) : undefined;
	}

	protected override appeared(k: KeyCtx<Settings>): void {
		store.watchVoice(k.action.id);
		void store.fetchVoiceGroups().then((c) => c && store.emit("change"));
		const key = this.key(k);
		if (key === "voiceDown" || key === "voiceUp") void store.fetchVoiceConfig().then((c) => c && store.emit("change"));
	}

	protected override disappeared(id: string): void {
		store.unwatchVoice(id);
	}

	// ---- drawing --------------------------------------------------------------------------
	protected draw(k: KeyCtx<Settings>): Promise<void> {
		const key = this.key(k);
		const busy = store.busy.has(k.action.id);
		const dots = busy ? "..." : undefined;
		if (!store.serverOnline) return this.paint(k, face({ bg: C.server, main: "OFFLINE", mainColor: C.dim }));
		const cur = store.currentTarget();
		const page = store.talkPage;
		const noPage = !store.operator || !page;
		switch (key) {
			case "groups":
				return this.paint(k, face({ bg: C.live, icon: ICONS.users, main: "GROUPS" }));
			case "all":
				return this.paint(k, face({ bg: C.live, icon: ICONS.globe, main: "ALL" }));
			case "back":
				return this.paint(k, face({ bg: C.idle, icon: ICONS.sound, main: "BACK" }));
			case "group": {
				const g = this.slotGroup(k);
				if (!g) return this.paint(k, EMPTY);
				const inCall = sameTarget(page?.joined, { type: "group", id: g.id });
				return this.paint(k, face({ bg: inCall ? C.ok : C.live, icon: ICONS.users, main: g.name }));
			}
			case "groupAdd": {
				const g = this.targetGroup();
				const h = store.headsetById(store.selectedId);
				if (!g || !h) return this.paint(k, EMPTY);
				const member = g.headsetIds.includes(h.ID);
				return this.paint(k, face({ bg: member ? C.ok : C.idle, icon: member ? ICONS.userMinus : ICONS.userPlus, main: `${member ? "-" : "+"} ${h.Name}`, bottom: dots }));
			}
			case "voiceDown":
			case "voiceUp": {
				const up = key === "voiceUp";
				const v = store.minVoicePct;
				return this.paint(k, face({ bg: C.idle, top: v === undefined ? undefined : `${v}%`, icon: up ? ICONS.volUp : ICONS.volDown, main: up ? "VOICE +" : "VOICE -", bottom: dots }));
			}
			case "mode": {
				if (noPage) return this.noPage(k);
				const phone = page!.mode === "phone";
				return this.paint(k, face({ bg: C.starting, icon: phone ? ICONS.phone : ICONS.walkie, main: phone ? "PHONE" : "WALKIE", bottom: dots }));
			}
			case "join": {
				if (noPage) return this.noPage(k);
				if (sameTarget(page!.joined, cur)) return this.paint(k, face({ bg: C.ok, icon: ICONS.phone, main: "IN CALL", bottom: dots }));
				// amber: already in another call, a press switches to this one
				return this.paint(k, face({ bg: page!.joined ? C.warn : C.idle, icon: ICONS.phone, main: "CALL", bottom: dots }));
			}
			case "mute": {
				if (noPage) return this.noPage(k);
				if (!page!.joined) return this.paint(k, face({ bg: C.server, icon: ICONS.mic, main: "MUTE", mainColor: C.dim }));
				if (page!.muted) return this.paint(k, face({ bg: C.warn, icon: ICONS.micOff, main: "MUTED", bottom: dots }));
				return this.paint(k, face({ bg: C.idle, icon: ICONS.mic, main: "MUTE", bottom: dots }));
			}
			case "stopAll": {
				const talking = (store.voice?.operators.length ?? 0) > 0;
				return this.paint(k, face({ bg: C.danger, icon: ICONS.alert, main: "STOP ALL", border: talking ? "#ffffff" : undefined, bottom: dots }));
			}
		}
		return Promise.resolve();
	}

	private noPage(k: KeyCtx<Settings>): Promise<void> {
		return this.paint(k, face({ bg: C.server, icon: ICONS.alert, main: "NO TALK PAGE", mainColor: C.dim }));
	}

	// ---- presses --------------------------------------------------------------------------
	protected async press(k: KeyCtx<Settings>): Promise<void> {
		const key = this.key(k);
		const cur = store.currentTarget();
		const page = store.talkPage;
		switch (key) {
			case "groups":
				void store.fetchVoiceGroups().then((c) => c && store.emit("change"));
				return switchTo(k.action, PROFILES.groups);
			case "all":
				store.talkTarget = { type: "all", id: 0 };
				store.emit("change");
				return switchTo(k.action, PROFILES.talk);
			case "group": {
				const g = this.slotGroup(k);
				if (!g) return;
				store.talkTarget = { type: "group", id: g.id };
				store.emit("change");
				return switchTo(k.action, PROFILES.talk);
			}
			case "back":
				store.talkTarget = { type: "headset", id: store.selectedId };
				store.emit("change");
				return switchTo(k.action, PROFILES.sound);
			case "groupAdd": {
				const g = this.targetGroup();
				const h = store.headsetById(store.selectedId);
				if (!g || !h) return;
				const member = g.headsetIds.includes(h.ID);
				await this.busyRun(k, async () => {
					const r = await post("/api/voice/groups/member", { groupId: g.id, headsetId: h.ID, action: member ? "remove" : "add" }, 8000);
					if (!r.ok) streamDeck.logger.warn(`group member ${member ? "remove" : "add"} failed: ${r.error}`);
					await store.fetchVoiceGroups();
					return r.ok;
				});
				return;
			}
			case "voiceDown":
			case "voiceUp":
				await this.busyRun(k, () => this.setMinVoice(key === "voiceUp" ? this.step(k) : -this.step(k)));
				return;
			case "mode":
				if (!store.operator || !page) return k.action.showAlert();
				await this.busyRun(k, () => this.remote(page.mode === "phone" ? "walkie" : "phone"));
				return;
			case "join": {
				if (!store.operator || !page) return k.action.showAlert();
				if (cur.type !== "all" && cur.id <= 0) return k.action.showAlert();
				const leave = sameTarget(page.joined, cur);
				await this.busyRun(k, () => (leave ? this.remote("leave") : this.remote("join", cur)));
				return;
			}
			case "mute":
				if (!store.operator || !page || !page.joined) return k.action.showAlert();
				await this.busyRun(k, () => this.remote(page.muted ? "unmute" : "mute"));
				return;
			case "stopAll":
				await this.busyRun(k, async () => {
					const r = await post("/api/voice/stop-all", {}, 15000);
					void store.fetchVoiceState().then(() => store.emit("change"));
					return r.ok;
				});
				return;
		}
	}

	/** One-shot command for the Talk page of this computer. */
	private async remote(act: "join" | "leave" | "mute" | "unmute" | "phone" | "walkie", target?: TalkTarget): Promise<boolean> {
		const body: any = { operator: store.operator, action: act, holdId: randomUUID() };
		if (target) body.target = { type: target.type, id: target.type === "all" ? 0 : target.id };
		const r = await post("/api/voice/remote-ptt", body, 4000);
		if (!r.ok) streamDeck.logger.warn(`remote ${act} failed: ${r.error}`);
		store.refreshTalkSoon();
		return r.ok;
	}

	/**
	 * Changes the headset speaker level of every headset (PTT.headset_speaker_pct, was min_voice_volume_pct)
	 * through POST /api/voice/levels, which writes that one key only: a whole-config save could overwrite an edit
	 * made meanwhile on the configuration page.
	 */
	private async setMinVoice(delta: number): Promise<boolean> {
		const l = await get<any>("/api/voice/levels", 8000);
		const cur = Number(l.ok && l.data && l.data.speaker !== undefined ? l.data.speaker : (store.minVoicePct ?? 50));
		const base = Number.isFinite(cur) ? cur : 50;
		const next = Math.max(0, Math.min(100, base + delta));
		if (next === base) return true;
		const r = await post("/api/voice/levels", { headsetId: 0, kind: "speaker", value: next }, 15000);
		if (!r.ok) {
			streamDeck.logger.warn(`speaker level save failed: ${r.error}`);
			return false;
		}
		store.minVoicePct = next;
		store.emit("change");
		setTimeout(() => void store.fetchVoiceConfig().then((ch) => ch && store.emit("change")), 1500);
		return true;
	}

	private async busyRun(k: KeyCtx<Settings>, fn: () => Promise<boolean>): Promise<void> {
		if (store.busy.has(k.action.id)) return;
		store.busy.add(k.action.id);
		void this.safeDraw(k);
		let ok = false;
		try {
			ok = await fn();
		} finally {
			store.busy.delete(k.action.id);
			void this.safeDraw(k);
		}
		if (ok) await k.action.showOk();
		else await k.action.showAlert();
	}
}
