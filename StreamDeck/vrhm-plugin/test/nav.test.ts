// Unit tests of the page navigation, group key and voice level helpers (no Stream Deck runtime needed).
import { test } from "node:test";
import assert from "node:assert/strict";
import { effectiveLevel, effectivePage, groupColor, groupSlot, nextPage, pageCount, pageSlot, parseLevels, prevPage, stepLevel, textOn } from "../src/nav-math.js";

test("pageCount: 4 headsets per page, at least one page", () => {
	assert.equal(pageCount(0), 1);
	assert.equal(pageCount(4), 1);
	assert.equal(pageCount(5), 2);
	assert.equal(pageCount(8), 2);
	assert.equal(pageCount(9), 3);
});

test("effectivePage: clamped when headsets were removed", () => {
	assert.equal(effectivePage(2, 5), 1);
	assert.equal(effectivePage(-1, 9), 0);
	assert.equal(effectivePage(NaN, 9), 0);
	assert.equal(effectivePage(1, 9), 1);
});

test("nextPage / prevPage wrap around", () => {
	assert.equal(nextPage(0, 9), 1);
	assert.equal(nextPage(2, 9), 0);
	assert.equal(prevPage(0, 9), 2); // from page 1 to the last page
	assert.equal(prevPage(1, 9), 0);
	assert.equal(nextPage(0, 3), 0); // one page only
	assert.equal(prevPage(0, 3), 0);
});

test("pageSlot: column of the page shown", () => {
	assert.equal(pageSlot(0, 1, 6), 1);
	assert.equal(pageSlot(1, 1, 6), 5);
	assert.equal(pageSlot(1, 4, 6), 8); // past the list: the key draws black
	assert.equal(pageSlot(3, 2, 6), 6); // page clamped to the last one
});

test("textOn: dark text on light group colours", () => {
	assert.equal(textOn("#ffff00"), "#111111");
	assert.equal(textOn("#3b82f6"), "#ffffff");
	assert.equal(textOn("#fff"), "#111111");
	assert.equal(textOn("red"), "#ffffff");
});

test("groupColor: hex colours only", () => {
	assert.equal(groupColor("#3b82f6", "#000"), "#3b82f6");
	assert.equal(groupColor("", "#000"), "#000");
	assert.equal(groupColor('red" onload="x', "#000"), "#000");
});

test("groupSlot: groups, then ALL, then nothing", () => {
	const g = ["A", "B"];
	assert.deepEqual(groupSlot(g, 1), { kind: "group", group: "A" });
	assert.deepEqual(groupSlot(g, 2), { kind: "group", group: "B" });
	assert.deepEqual(groupSlot(g, 3), { kind: "all" });
	assert.deepEqual(groupSlot(g, 4), { kind: "none" });
	assert.deepEqual(groupSlot([], 1), { kind: "all" });
	assert.deepEqual(groupSlot(g, 0), { kind: "none" });
});

test("parseLevels + effectiveLevel: headset, then group, then global", () => {
	const lv = parseLevels({ speaker: 80, mic: 120, headsets: [{ id: 3, speaker: 40, mic: null }], groups: [{ id: 7, speaker: 60, mic: 150 }] })!;
	assert.ok(lv);
	assert.equal(effectiveLevel(lv, "speaker", { type: "headset", id: 3 }, 7), 40);
	assert.equal(effectiveLevel(lv, "mic", { type: "headset", id: 3 }, 7), 150);
	assert.equal(effectiveLevel(lv, "mic", { type: "headset", id: 3 }), 120);
	assert.equal(effectiveLevel(lv, "speaker", { type: "group", id: 7 }), 60);
	assert.equal(effectiveLevel(lv, "speaker", { type: "group", id: 8 }), 80);
	assert.equal(effectiveLevel(lv, "mic", { type: "all", id: 0 }), 120);
	assert.equal(parseLevels(null), null);
});

test("stepLevel: stays within 0..max", () => {
	assert.equal(stepLevel(95, 10, 100), 100);
	assert.equal(stepLevel(5, -10, 100), 0);
	assert.equal(stepLevel(190, 10, 200), 200);
	assert.equal(stepLevel(NaN, 10, 100), 10);
});
