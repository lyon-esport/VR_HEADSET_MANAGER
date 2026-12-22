// Base class of every VRHM key: keeps each visible key's settings, redraws them from the
// shared store, answers the property inspector datasources, and handles long presses.

import streamDeck, {
	type KeyAction,
	KeyDownEvent,
	KeyUpEvent,
	SendToPluginEvent,
	SingletonAction,
	DidReceiveSettingsEvent,
	WillAppearEvent,
	WillDisappearEvent,
} from "@elgato/streamdeck";
import type { JsonObject, JsonValue } from "@elgato/utils";
import { C, ICONS, face } from "./render";
import { store } from "./store";

export const PROFILES = {
	main: "profiles/vrhm-main",
	headset: "profiles/vrhm-headset",
	apps: "profiles/vrhm-apps",
	kiosks: "profiles/vrhm-kiosks",
	views: "profiles/vrhm-views",
	settings: "profiles/vrhm-settings",
	refresh: "profiles/vrhm-refresh",
	sound: "profiles/vrhm-sound",
	groups: "profiles/vrhm-groups",
	talk: "profiles/vrhm-talk",
	config: "profiles/vrhm-config",
	levels: "profiles/vrhm-levels",
};

/** A main page key (target "page:N"): its column follows the page shown. */
export function isPageTarget(target: string | undefined): boolean {
	return /^page:\d+$/.test((target ?? "").trim());
}

/** How long a failure face (NO ANSWER, NOT IN CALL...) stays on a key. */
export const FAIL_MS = 3000;

/** Black key: nothing there (a column without headset, a slot past the list). */
export const EMPTY = face({ bg: "#000000" });

/** Face of a failed press: says why, instead of the bare Stream Deck alert triangle. */
export function failFace(text: string): string {
	return face({ bg: C.danger, icon: ICONS.alert, main: text });
}

export const LONG_PRESS_MS = 700;

export type KeyCtx<S extends JsonObject> = { action: KeyAction<S>; settings: S; column: number; row: number };

export abstract class VrhmAction<S extends JsonObject> extends SingletonAction<S> {
	protected keys = new Map<string, KeyCtx<S>>();
	private lastImage = new Map<string, string>();
	private lastTitle = new Map<string, string>();
	private downAt = new Map<string, NodeJS.Timeout>();
	private longFired = new Set<string>();
	/** Failure face shown on a key until `until` (see fail()). */
	private failed = new Map<string, { text: string; until: number }>();
	private subscribed = false;

	/** Draw one key from the store. */
	protected abstract draw(k: KeyCtx<S>): Promise<void> | void;
	/** Short press (or the only press when hasLongPress() is false). */
	protected abstract press(k: KeyCtx<S>): Promise<void> | void;
	/** Long press (held LONG_PRESS_MS). Return false when the key has none. */
	protected longPress(_k: KeyCtx<S>): Promise<void> | void | false {
		return false;
	}
	protected hasLongPress(_k: KeyCtx<S>): boolean {
		return false;
	}
	/** Called when a key appears (after settings stored). */
	protected appeared(_k: KeyCtx<S>): void {}
	protected disappeared(_id: string): void {}

	private subscribe(): void {
		if (this.subscribed) return;
		this.subscribed = true;
		store.on("change", () => this.redrawAll());
	}

	redrawAll(): void {
		for (const k of this.keys.values()) void this.safeDraw(k);
	}

	protected async safeDraw(k: KeyCtx<S>): Promise<void> {
		try {
			const f = this.failed.get(k.action.id);
			if (f && f.until > Date.now()) {
				await this.paint(k, failFace(f.text));
				return;
			}
			if (f) this.failed.delete(k.action.id);
			await this.draw(k);
		} catch (e) {
			streamDeck.logger.error(`draw failed: ${e}`);
		}
	}

	/**
	 * Shows why a press did nothing (NO TALK PAGE, NOT IN CALL, OFFLINE, NO ANSWER, NO TARGET) for FAIL_MS,
	 * then the normal face again. Also logs one warning line.
	 */
	protected fail(k: KeyCtx<S>, text: string, why = ""): void {
		streamDeck.logger.warn(`key ${k.column},${k.row}: ${text}${why ? " (" + why + ")" : ""}`);
		this.failed.set(k.action.id, { text, until: Date.now() + FAIL_MS });
		void this.safeDraw(k);
		setTimeout(() => {
			const cur = this.keys.get(k.action.id);
			if (cur) void this.safeDraw(cur);
		}, FAIL_MS + 50);
	}

	/** setImage / setTitle only when the value changed (avoids flooding Stream Deck). */
	protected async paint(k: KeyCtx<S>, image: string, title = ""): Promise<void> {
		const id = k.action.id;
		if (this.lastImage.get(id) !== image) {
			this.lastImage.set(id, image);
			await k.action.setImage(image);
		}
		if (this.lastTitle.get(id) !== title) {
			this.lastTitle.set(id, title);
			await k.action.setTitle(title);
		}
	}

	override async onWillAppear(ev: WillAppearEvent<S>): Promise<void> {
		if (!ev.action.isKey()) return;
		store.start();
		this.subscribe();
		const c = (ev.payload as any).coordinates ?? { column: 0, row: 0 };
		const k: KeyCtx<S> = { action: ev.action, settings: ev.payload.settings, column: c.column ?? 0, row: c.row ?? 0 };
		this.keys.set(ev.action.id, k);
		this.lastImage.delete(ev.action.id);
		this.lastTitle.delete(ev.action.id);
		this.appeared(k);
		await this.safeDraw(k);
	}

	override onWillDisappear(ev: WillDisappearEvent<S>): void {
		// A key removed (or a page switched) while held must not fire its long press later.
		const t = this.downAt.get(ev.action.id);
		if (t) clearTimeout(t);
		this.downAt.delete(ev.action.id);
		this.longFired.delete(ev.action.id);
		this.failed.delete(ev.action.id);
		this.keys.delete(ev.action.id);
		this.lastImage.delete(ev.action.id);
		this.lastTitle.delete(ev.action.id);
		this.disappeared(ev.action.id);
	}

	override async onDidReceiveSettings(ev: DidReceiveSettingsEvent<S>): Promise<void> {
		const k = this.keys.get(ev.action.id);
		if (!k) return;
		k.settings = ev.payload.settings;
		this.lastImage.delete(k.action.id);
		this.appeared(k);
		await this.safeDraw(k);
	}

	override onKeyDown(ev: KeyDownEvent<S>): void {
		const k = this.keys.get(ev.action.id);
		if (!k) return;
		k.settings = ev.payload.settings;
		this.longFired.delete(k.action.id);
		if (this.hasLongPress(k)) {
			const t = setTimeout(() => {
				this.longFired.add(k.action.id);
				this.downAt.delete(k.action.id);
				void this.run(k, () => this.longPress(k));
			}, LONG_PRESS_MS);
			this.downAt.set(k.action.id, t);
		}
	}

	override async onKeyUp(ev: KeyUpEvent<S>): Promise<void> {
		const k = this.keys.get(ev.action.id);
		if (!k) return;
		const t = this.downAt.get(k.action.id);
		if (t) clearTimeout(t);
		this.downAt.delete(k.action.id);
		if (this.longFired.has(k.action.id)) {
			this.longFired.delete(k.action.id);
			return;
		}
		await this.run(k, () => this.press(k));
	}

	/**
	 * Runs one request with the key showing "..." (store.busy), then the OK tick or the alert.
	 * A second press while it runs is ignored. refresh: re-read the status right after.
	 */
	protected async busyRun(k: KeyCtx<S>, fn: () => Promise<boolean>, refresh = false): Promise<void> {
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
		if (refresh) store.refreshSoon();
	}

	private async run(k: KeyCtx<S>, fn: () => unknown): Promise<void> {
		try {
			await fn();
		} catch (e) {
			streamDeck.logger.error(`action failed: ${e}`);
			await k.action.showAlert();
		}
	}

	/** Property inspector datasources: {event:"getTargets"} etc. */
	override async onSendToPlugin(ev: SendToPluginEvent<JsonValue, S>): Promise<void> {
		const p = ev.payload as any;
		if (!p || typeof p !== "object" || !p.event) return;
		if (p.event === "getTargets") {
			const items: { label: string; value: string }[] = [];
			items.push({ value: "", label: this.defaultTargetLabel() });
			if (this.allowSelectedTarget()) items.push({ value: "selected", label: "Selected headset (config page)" });
			const n = Math.max(store.headsets.length, 5);
			for (let i = 1; i <= n; i++) {
				const h = store.headsets[i - 1];
				items.push({ value: `slot:${i}`, label: `Slot ${i}${h ? " (now " + h.Name + ")" : ""}` });
			}
			for (const h of store.headsets) items.push({ value: `id:${h.ID}`, label: `Always: ${h.Name} (#${h.ID})` });
			await streamDeck.ui.sendToPropertyInspector({ event: "getTargets", items });
		}
	}

	protected allowSelectedTarget(): boolean {
		return true;
	}

	/** Label of the empty target value in the property inspector. */
	protected defaultTargetLabel(): string {
		return "Default: slot = key column";
	}

	/** Default slot of a key placed on the deck: its column + 1. */
	protected fallbackSlot(k: KeyCtx<S>): number {
		return k.column + 1;
	}
}

export async function switchTo(action: KeyAction<any>, profile: string): Promise<void> {
	await streamDeck.profiles.switchToProfile(action.device.id, profile);
}

/** Flash a key title for a moment (e.g. "HOLD"). */
export function flashTitle(action: KeyAction<any>, text: string, ms = 1200): void {
	void action.setTitle(text);
	setTimeout(() => void action.setTitle(""), ms);
}
