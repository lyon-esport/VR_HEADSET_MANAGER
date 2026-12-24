// VR Headset Manager - Stream Deck plugin entry point.
// Talks only to the existing VRHM web API (no connector). Server address = global setting
// `serverUrl` (default http://localhost:8080), editable from any key's property inspector, or set
// by the VRHM Headset Toolbox through the deep link
// streamdeck://plugins/message/com.lyonesport.vrhm/server?url=http://<host>:<port>

import streamDeck from "@elgato/streamdeck";
import { getServerUrl, setServerUrl } from "./api";
import { CommandAction } from "./actions/command";
import { NavAction } from "./actions/nav";
import { HeadsetStatusAction } from "./actions/headset-status";
import { PttAction } from "./actions/ptt";
import { SoundAction } from "./actions/sound";
import { SettingAction } from "./actions/settings";
import { AppSlotAction, KioskSlotAction } from "./actions/slots";
import { TimerAction } from "./actions/timer";
import { ViewSlotAction } from "./actions/views";
import { store } from "./store";

/** mainPage / selectedId: the deck opens where it was left (saved by store.onNavChange). */
type GlobalSettings = { serverUrl?: string; mainPage?: number; selectedId?: number };

streamDeck.logger.setLevel("info");

streamDeck.actions.registerAction(new HeadsetStatusAction());
streamDeck.actions.registerAction(new CommandAction());
streamDeck.actions.registerAction(new TimerAction());
streamDeck.actions.registerAction(new AppSlotAction());
streamDeck.actions.registerAction(new KioskSlotAction());
streamDeck.actions.registerAction(new ViewSlotAction());
streamDeck.actions.registerAction(new SettingAction());
streamDeck.actions.registerAction(new PttAction());
streamDeck.actions.registerAction(new SoundAction());
streamDeck.actions.registerAction(new NavAction());

streamDeck.settings.onDidReceiveGlobalSettings<GlobalSettings>((ev) => {
	setServerUrl(ev.settings.serverUrl);
	store.refreshSoon(0);
});

// Deep link /server?url=...: accepted only when that address answers GET /api/version as a VRHM
// server, so a stray link cannot point the deck at an unrelated host. The log line is what the
// toolbox waits for to confirm the address was taken.
streamDeck.system.onDidReceiveDeepLink(async (ev) => {
	if (ev.url.path.replace(/\/+$/, "") !== "/server") return;
	let raw = (ev.url.queryParameters.get("url") ?? "").trim();
	if (!/^https?:\/\//i.test(raw)) raw = "http://" + raw;
	let base: string;
	try {
		const u = new URL(raw);
		if (u.protocol !== "http:" && u.protocol !== "https:") throw new Error("scheme");
		base = u.origin;
	} catch {
		streamDeck.logger.warn(`deep link: invalid server address '${raw}'`);
		return;
	}
	try {
		const res = await fetch(base + "/api/version", { signal: AbortSignal.timeout(4000) });
		const data: any = await res.json();
		if (!res.ok || data?.app !== "VRHM") throw new Error("not a VRHM server");
	} catch (e) {
		streamDeck.logger.warn(`deep link: ${base} refused (${e})`);
		return;
	}
	const g = await streamDeck.settings.getGlobalSettings<GlobalSettings>();
	await streamDeck.settings.setGlobalSettings<GlobalSettings>({ ...g, serverUrl: base });
	setServerUrl(base);
	store.refreshSoon(0);
	streamDeck.logger.info(`VRHM server set by deep link: ${getServerUrl()}`);
});

// Page and selected headset saved a moment after they change, merged with the other global settings
// (serverUrl): a write must never drop the server address.
let navSave: NodeJS.Timeout | undefined;
store.onNavChange = () => {
	if (navSave) clearTimeout(navSave);
	navSave = setTimeout(async () => {
		try {
			const cur = await streamDeck.settings.getGlobalSettings<GlobalSettings>();
			if (cur.mainPage === store.mainPage && cur.selectedId === store.selectedId) return;
			await streamDeck.settings.setGlobalSettings<GlobalSettings>({ ...cur, mainPage: store.mainPage, selectedId: store.selectedId });
		} catch (e) {
			streamDeck.logger.warn(`page save failed: ${e}`);
		}
	}, 1000);
};

await streamDeck.connect();
const g = await streamDeck.settings.getGlobalSettings<GlobalSettings>();
setServerUrl(g.serverUrl);
if (Number.isFinite(Number(g.mainPage))) store.mainPage = Math.max(0, Math.floor(Number(g.mainPage)));
if (Number.isFinite(Number(g.selectedId))) store.selectedId = Math.max(0, Math.floor(Number(g.selectedId)));
store.start();
