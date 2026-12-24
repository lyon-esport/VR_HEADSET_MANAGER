// Navigation keys. The `key` setting picks what the key does:
//   config : gear of the main page (top right), opens the config page.
//   blank  : black key, does nothing (main page, middle right: unassigned for now).
//   page   : main page, bottom right. Short press = next page of 4 headsets, hold = previous page
//            (from page 1 to the last). Black when there are 4 headsets or fewer.
//   back   : BACK key; the `to` setting names the page: main, config, groups, talk, headset, levels
//            (levels = the page the levels page was opened from).
//   server : config page: VRHM server online / offline and its version; press = check again.
//   talk   : config page: opens the Talk groups page.
//   plugin : config page: plugin version; press = reload (polls restarted, Talk page found again).

import streamDeck, { action } from "@elgato/streamdeck";
import { get } from "../api";
import { EMPTY, KeyCtx, PROFILES, VrhmAction, switchTo } from "../common";
import { C, ICONS, face } from "../render";
import { store } from "../store";

type Key = "config" | "blank" | "page" | "back" | "server" | "talk" | "plugin";
type To = "main" | "config" | "groups" | "talk" | "headset" | "levels";
type Settings = { key?: Key; to?: To };

const KEYS: Key[] = ["config", "blank", "page", "back", "server", "talk", "plugin"];
const BACK_TO: Record<Exclude<To, "levels">, string> = {
	main: PROFILES.main,
	config: PROFILES.config,
	groups: PROFILES.groups,
	talk: PROFILES.talk,
	headset: PROFILES.headset,
};

let serverVersion = "";
let versionAt = 0;
async function readVersion(force = false): Promise<void> {
	if (!force && Date.now() - versionAt < 30000) return;
	versionAt = Date.now();
	const r = await get<any>("/api/version", 4000);
	const v = r.ok && r.data?.app === "VRHM" ? String(r.data.version ?? "") : "";
	if (v !== serverVersion) {
		serverVersion = v;
		store.emit("change");
	}
}

function pluginVersion(): string {
	try {
		return String(streamDeck.info.plugin.version ?? "");
	} catch {
		return "";
	}
}

@action({ UUID: "com.lyonesport.vrhm.nav" })
export class NavAction extends VrhmAction<Settings> {
	private key(k: KeyCtx<Settings>): Key {
		const v = k.settings.key;
		return v && KEYS.includes(v) ? v : "blank";
	}

	protected override hasLongPress(k: KeyCtx<Settings>): boolean {
		return this.key(k) === "page" && store.pages() > 1;
	}

	protected override appeared(k: KeyCtx<Settings>): void {
		if (this.key(k) === "server") void readVersion();
		if (this.key(k) === "talk") void store.fetchVoiceGroups().then((c) => c && store.emit("change"));
	}

	protected draw(k: KeyCtx<Settings>): Promise<void> {
		switch (this.key(k)) {
			case "blank":
				return this.paint(k, EMPTY);
			case "config":
				return this.paint(k, face({ bg: C.idle, icon: ICONS.gear, main: "CONFIG" }));
			case "page": {
				const n = store.pages();
				if (n <= 1) return this.paint(k, EMPTY);
				return this.paint(k, face({ bg: C.live, top: "PAGE", main: `${store.page() + 1}/${n}`, bottom: "hold = back" }));
			}
			case "back":
				return this.paint(k, face({ bg: C.idle, icon: ICONS.back, main: "BACK" }));
			case "server": {
				void readVersion();
				if (!store.serverOnline) return this.paint(k, face({ bg: C.rec, top: "SERVER", main: "OFFLINE" }));
				return this.paint(k, face({ bg: C.ok, top: "SERVER", main: "ONLINE", bottom: serverVersion || undefined }));
			}
			case "talk":
				return this.paint(k, face({ bg: C.live, icon: ICONS.users, main: "TALK", bottom: "groups >" }));
			case "plugin": {
				const busy = store.busy.has(k.action.id);
				return this.paint(k, face({ bg: C.idle, top: "PLUGIN", icon: ICONS.refresh, main: busy ? "..." : "RELOAD", bottom: pluginVersion() || undefined }));
			}
		}
		return Promise.resolve();
	}

	protected async press(k: KeyCtx<Settings>): Promise<void> {
		switch (this.key(k)) {
			case "blank":
				return;
			case "config":
				return switchTo(k.action, PROFILES.config);
			case "page":
				if (store.pages() <= 1) return;
				store.setPage((store.page() + 1) % store.pages());
				return;
			case "back": {
				const to = k.settings.to ?? "main";
				const dest = to === "levels" ? store.levelsReturn || PROFILES.main : (BACK_TO[to] ?? PROFILES.main);
				if (to === "talk" || dest === PROFILES.talk) store.emit("change");
				return switchTo(k.action, dest);
			}
			case "server":
				await store.reload();
				await readVersion(true);
				if (!store.serverOnline) this.fail(k, "OFFLINE", "server check");
				else await k.action.showOk();
				return;
			case "talk":
				void store.fetchVoiceGroups().then((c) => c && store.emit("change"));
				return switchTo(k.action, PROFILES.groups);
			case "plugin":
				if (store.busy.has(k.action.id)) return;
				store.busy.add(k.action.id);
				void this.safeDraw(k);
				try {
					await store.reload();
				} finally {
					store.busy.delete(k.action.id);
				}
				streamDeck.logger.info("plugin reloaded from the config page");
				if (!store.serverOnline) this.fail(k, "OFFLINE", "reload");
				else {
					void this.safeDraw(k);
					await k.action.showOk();
				}
				return;
		}
	}

	protected override longPress(k: KeyCtx<Settings>): void {
		if (this.key(k) !== "page" || store.pages() <= 1) return;
		store.setPage((store.page() - 1 + store.pages()) % store.pages());
	}
}
