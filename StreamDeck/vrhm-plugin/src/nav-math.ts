// Pure helpers of the page navigation, group keys and voice levels (no Stream Deck runtime: unit tested).

/** Headset columns of the main page (the 5th column holds the navigation keys). */
export const MAIN_COLUMNS = 4;

/** Number of main pages for `count` headsets (at least 1). */
export function pageCount(count: number): number {
	return Math.max(1, Math.ceil(Math.max(0, count) / MAIN_COLUMNS));
}

/** The page actually shown: `page` clamped to the pages that exist now (headsets may have been removed). */
export function effectivePage(page: number, count: number): number {
	const p = Number.isFinite(page) ? Math.floor(page) : 0;
	return Math.min(Math.max(0, p), pageCount(count) - 1);
}

/** Next page (short press), wrapping from the last page to the first. */
export function nextPage(page: number, count: number): number {
	const n = pageCount(count);
	return (effectivePage(page, count) + 1) % n;
}

/** Previous page (long press), wrapping from the first page to the last. */
export function prevPage(page: number, count: number): number {
	const n = pageCount(count);
	return (effectivePage(page, count) - 1 + n) % n;
}

/** 1-based headset slot of column key `col` (1..4) on page `page`. */
export function pageSlot(page: number, col: number, count: number): number {
	return effectivePage(page, count) * MAIN_COLUMNS + col;
}

/** Text colour readable on `bg` (#rgb or #rrggbb): dark on light colours (yellow), white otherwise. */
export function textOn(bg: string): string {
	const m = /^#?([0-9a-f]{3}|[0-9a-f]{6})$/i.exec((bg ?? "").trim());
	if (!m) return "#ffffff";
	let h = m[1];
	if (h.length === 3) h = h.split("").map((c) => c + c).join("");
	const r = parseInt(h.slice(0, 2), 16);
	const g = parseInt(h.slice(2, 4), 16);
	const b = parseInt(h.slice(4, 6), 16);
	// Perceived brightness (ITU-R BT.601).
	return 0.299 * r + 0.587 * g + 0.114 * b > 160 ? "#111111" : "#ffffff";
}

/** A group colour usable in an SVG fill, or `fallback` when missing / not a hex colour. */
export function groupColor(color: string | undefined, fallback: string): string {
	const c = (color ?? "").trim();
	return /^#([0-9a-f]{3}|[0-9a-f]{6})$/i.test(c) ? c : fallback;
}

/** Key of the groups page at `slot` (1-based): a group, ALL right after the last group, else nothing. */
export function groupSlot<G>(groups: G[], slot: number): { kind: "group"; group: G } | { kind: "all" } | { kind: "none" } {
	if (!Number.isFinite(slot) || slot < 1) return { kind: "none" };
	if (slot <= groups.length) return { kind: "group", group: groups[slot - 1] };
	if (slot === groups.length + 1) return { kind: "all" };
	return { kind: "none" };
}

export type LevelPair = { speaker?: number | null; mic?: number | null };
export type VoiceLevels = {
	speaker: number;
	mic: number;
	headsets: Map<number, LevelPair>;
	groups: Map<number, LevelPair>;
};

/** Highest value of each voice level (modules\voice_ptt.ps1 $script:VoiceLevelMax). */
export const LEVEL_MAX: Record<"speaker" | "mic", number> = { speaker: 100, mic: 200 };

/**
 * Voice level `kind` of a target, as the server applies it: a headset's own value, else its group's, else the
 * global one; a group's own value, else the global one; all = the global value.
 */
export function effectiveLevel(lv: VoiceLevels, kind: "speaker" | "mic", target: { type: string; id: number }, groupOf?: number): number {
	const own = (p: LevelPair | undefined) => (p && p[kind] !== null && p[kind] !== undefined ? Number(p[kind]) : undefined);
	if (target.type === "headset") {
		const h = own(lv.headsets.get(target.id));
		if (h !== undefined) return h;
		if (groupOf) {
			const g = own(lv.groups.get(groupOf));
			if (g !== undefined) return g;
		}
	} else if (target.type === "group") {
		const g = own(lv.groups.get(target.id));
		if (g !== undefined) return g;
	}
	return kind === "speaker" ? lv.speaker : lv.mic;
}

/** `cur` moved by `delta`, kept within 0..max. */
export function stepLevel(cur: number, delta: number, max: number): number {
	const base = Number.isFinite(cur) ? cur : 0;
	return Math.max(0, Math.min(max, Math.round(base + delta)));
}

/** Parses GET /api/voice/levels into VoiceLevels (null when the answer is not usable). */
export function parseLevels(data: any): VoiceLevels | null {
	if (!data || typeof data !== "object") return null;
	const map = (arr: any): Map<number, LevelPair> => {
		const m = new Map<number, LevelPair>();
		if (Array.isArray(arr)) {
			for (const e of arr) {
				const id = Number(e?.id);
				if (!Number.isFinite(id)) continue;
				m.set(id, { speaker: e.speaker ?? null, mic: e.mic ?? null });
			}
		}
		return m;
	};
	const sp = Number(data.speaker);
	const mi = Number(data.mic);
	return {
		speaker: Number.isFinite(sp) ? sp : 100,
		mic: Number.isFinite(mi) ? mi : 100,
		headsets: map(data.headsets),
		groups: map(data.groups),
	};
}
