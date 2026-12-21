// Unit tests of the pure helpers (no Stream Deck runtime needed).
// Run: npm test (compiles to test-build/ with tsc, then node --test).
import { test } from "node:test";
import assert from "node:assert/strict";
import { C, face, headsetLook, batteryText } from "../src/render.js";
import { displayName, setServerUrl, getServerUrl, DEFAULT_SERVER } from "../src/api.js";
import type { HeadsetStatus } from "../src/store.js";

const st = (p: Partial<HeadsetStatus>): HeadsetStatus => ({ id: 1, name: "Q3 BLUE", display_name: "Q3_BLUE", ping: false, adb: false, scrcpy: false, record: false, scrcpy_auto_restart: false, battery: "", ...p }) as HeadsetStatus;
const svgOf = (uri: string) => decodeURIComponent(uri.replace("data:image/svg+xml;charset=utf8,", ""));

test("headsetLook: state priority", () => {
	assert.deepEqual(headsetLook(undefined), { bg: C.offline, label: "?" });
	assert.equal(headsetLook(st({})).label, "OFF");
	assert.equal(headsetLook(st({ ping: true })).label, "NO ADB");
	assert.equal(headsetLook(st({ ping: true, adb: true })).label, "READY");
	assert.equal(headsetLook(st({ adb: true, scrcpy: true })).label, "LIVE");
	assert.equal(headsetLook(st({ scrcpy: true, scrcpy_starting: true })).label, "START");
});

test("batteryText: charging prefix and empty values", () => {
	assert.equal(batteryText(undefined), "");
	assert.equal(batteryText(st({ battery: "-" })), "");
	assert.equal(batteryText(st({ battery: " 87 %" })), "87%");
	assert.equal(batteryText(st({ battery: "87%", charging: true })), "+87%");
});

test("face: escapes text and returns an SVG data URI", () => {
	const uri = face({ bg: "#000", top: "a<b", main: "x&y", bottom: '"q"' });
	assert.ok(uri.startsWith("data:image/svg+xml;charset=utf8,"));
	const svg = svgOf(uri);
	assert.ok(svg.includes("a&lt;b"), svg);
	assert.ok(svg.includes("x&amp;y"), svg);
	assert.ok(!svg.includes("<b"), svg);
});

test("api: displayName and server URL normalisation", () => {
	assert.equal(displayName("Q3 BLUE 2"), "Q3_BLUE_2");
	assert.equal(displayName(undefined as unknown as string), "");
	setServerUrl("192.168.1.10:8080/");
	assert.equal(getServerUrl(), "http://192.168.1.10:8080");
	setServerUrl("  ");
	assert.equal(getServerUrl(), DEFAULT_SERVER);
});
