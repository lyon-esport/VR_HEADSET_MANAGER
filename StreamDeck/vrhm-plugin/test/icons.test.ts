// Shared icon cache (api.ts): one fetch per path, a failure is retried after ICON_RETRY_MS.
import { test } from "node:test";
import assert from "node:assert/strict";
import { cachedDataUri, peekDataUri, ICON_RETRY_MS } from "../src/api.js";

test("cachedDataUri: caches a success and retries a failure later", async (t) => {
	let calls = 0;
	let fail = true;
	(globalThis as any).fetch = async () => {
		calls++;
		if (fail) return { ok: false } as Response;
		return { ok: true, headers: new Headers({ "content-type": "image/png" }), arrayBuffer: async () => new Uint8Array([1, 2]).buffer } as unknown as Response;
	};
	let now = 1_000_000;
	t.mock.method(Date, "now", () => now);

	assert.equal(await cachedDataUri("/i/a.png"), null);
	assert.equal(calls, 1);
	fail = false;
	assert.equal(await cachedDataUri("/i/a.png"), null, "failure kept until the retry delay");
	assert.equal(calls, 1);
	now += ICON_RETRY_MS;
	const uri = await cachedDataUri("/i/a.png");
	assert.equal(uri, "data:image/png;base64,AQI=");
	assert.equal(calls, 2);
	now += 10 * ICON_RETRY_MS;
	assert.equal(await cachedDataUri("/i/a.png"), uri, "a success is never refetched");
	assert.equal(calls, 2);
	assert.equal(peekDataUri("/i/a.png"), uri);
});

test("peekDataUri: undefined while loading, then calls back once", async () => {
	(globalThis as any).fetch = async () => ({ ok: true, headers: new Headers(), arrayBuffer: async () => new Uint8Array([7]).buffer }) as unknown as Response;
	let loaded = 0;
	const done = new Promise<void>((r) => {
		assert.equal(peekDataUri("/i/b.png", () => { loaded++; r(); }), undefined);
	});
	await done;
	assert.equal(loaded, 1);
	assert.equal(peekDataUri("/i/b.png"), "data:image/png;base64,Bw==");
});
