import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { afterEach, describe, it } from "node:test";
import { JSDOM } from "jsdom";

// Renders the real web/index.html and web/app.js in a DOM (jsdom) with a stubbed fetch, so the outing screen is actually
// drawn. This is the test that would have caught the games form referring to a variable that was out of scope.
const WEB = resolve(import.meta.dirname, "../../web");
const fixture = JSON.parse(readFileSync(resolve(import.meta.dirname, "fixtures/outing-view.json"), "utf8"));
const ME = "11111111-1111-4111-8111-111111111111"; // Ana, who started the fixture outing
const GLOBALS = ["window", "document", "Node", "localStorage", "location", "history", "navigator", "fetch", "setInterval"] as const;

interface Sent { method: string; path: string; body: any }
let cleanup: (() => void)[] = [];
afterEach(() => {
  for (const f of cleanup.splice(0).reverse()) f();
});

function outingReply(patch: (data: any) => void) {
  const reply = structuredClone(fixture);
  patch(reply.data);
  return reply;
}

/** Boots the client on /join/CODE as Ana, with the given outing as the server's answer to every outing request. */
async function openClient(reply: any, extra: (sent: Sent, path: string) => any = () => undefined) {
  const dom = new JSDOM(readFileSync(resolve(WEB, "index.html"), "utf8"), { url: `http://localhost/join/${reply.outingCode}`, pretendToBeVisual: true });
  const w = dom.window as any;
  w.scrollTo = () => undefined;
  w.localStorage.setItem("spokane19th.token", "test-token");
  const sent: Sent[] = [];
  const intervals: ReturnType<typeof setInterval>[] = [];
  const realSetInterval = globalThis.setInterval;
  const fakeFetch = async (url: string, init: any = {}) => {
    const path = String(url).replace(/^\/api\/v1/, "");
    const entry: Sent = { method: init.method ?? "GET", path, body: init.body ? JSON.parse(init.body) : undefined };
    sent.push(entry);
    const custom = extra(entry, path);
    const json = custom ?? (path === "/auth/me" ? { schemaVersion: 1, data: { golferId: ME, name: "Ana" } } : reply);
    return { ok: true, status: 200, json: async () => json };
  };
  const values: Record<string, unknown> = {
    window: w, document: w.document, Node: w.Node, localStorage: w.localStorage, location: w.location, history: w.history,
    navigator: w.navigator, fetch: fakeFetch,
    setInterval: ((fn: () => void, ms?: number) => { const id = realSetInterval(fn, ms); intervals.push(id); return id; }) as typeof setInterval,
  };
  const saved = new Map<string, PropertyDescriptor | undefined>();
  for (const k of GLOBALS) {
    saved.set(k, Object.getOwnPropertyDescriptor(globalThis, k));
    Object.defineProperty(globalThis, k, { value: values[k], configurable: true, writable: true });
  }
  cleanup.push(() => {
    for (const id of intervals) clearInterval(id);
    for (const [k, d] of saved) { if (d) Object.defineProperty(globalThis, k, d); else delete (globalThis as any)[k]; }
    w.close();
  });
  await import(pathToFileURL(resolve(WEB, "app.js")).href + `?client=${Math.random()}`);
  for (let i = 0; i < 100 && !w.document.querySelector("#app h1"); i++) await new Promise((ok) => setTimeout(ok, 10));
  return { doc: w.document as Document, w, sent };
}

describe("web client draws the outing screen (jsdom)", () => {
  it("an open outing the golfer started: games form, enabled Save button, no error notice", async () => {
    const reply = outingReply((d) => {
      d.outing.status = "open";
      delete d.outing.gamesLocked;
      delete d.outing.gamesLockedAt;
      d.games = [{ gameKind: "skins", stakeCents: 500, enabled: true, skinsCarryover: true, nassauAutoPress: false }];
      d.gamesVersion = "ver-open-1";
    });
    const { doc } = await openClient(reply);
    assert.equal(doc.querySelector("#app h1")?.textContent, fixture.data.outing.courseName);
    assert.equal(doc.getElementById("notice")?.hidden, true, doc.getElementById("notice")?.textContent ?? "");
    const save = doc.querySelector("form.games button[type=submit]") as HTMLButtonElement | null;
    assert.ok(save, "the games form is drawn");
    assert.equal(save.disabled, false);
    assert.equal((doc.querySelector("#stake-skins") as HTMLInputElement).disabled, false);
  });

  it("saving the games sends the version the form was based on", async () => {
    const reply = outingReply((d) => {
      d.outing.status = "open";
      delete d.outing.gamesLocked;
      delete d.outing.gamesLockedAt;
      d.games = [{ gameKind: "skins", stakeCents: 500, enabled: true, skinsCarryover: true, nassauAutoPress: false }];
      d.gamesVersion = "ver-open-1";
    });
    const { doc, w, sent } = await openClient(reply);
    const form = doc.querySelector("form.games") as HTMLFormElement;
    form.dispatchEvent(new w.Event("submit", { cancelable: true, bubbles: true }));
    for (let i = 0; i < 100 && !sent.some((s) => s.method === "PUT"); i++) await new Promise((ok) => setTimeout(ok, 10));
    const put = sent.find((s) => s.method === "PUT" && s.path.endsWith("/games"));
    assert.ok(put, "a PUT /games was sent");
    assert.equal(put.body.baseVersion, "ver-open-1");
    assert.ok(Array.isArray(put.body.games) && put.body.games.length > 0);
  });

  it("a finished outing: games form is read-only and Save is disabled", async () => {
    const reply = outingReply((d) => {
      d.outing.status = "final";
    });
    const { doc } = await openClient(reply);
    assert.equal(doc.querySelector("#app h1")?.textContent, fixture.data.outing.courseName);
    assert.equal(doc.getElementById("notice")?.hidden, true, doc.getElementById("notice")?.textContent ?? "");
    const save = doc.querySelector("form.games button[type=submit]") as HTMLButtonElement | null;
    assert.ok(save, "the games form is drawn");
    assert.equal(save.disabled, true);
  });

  it("an outing whose games the first score locked: terms are shown read-only", async () => {
    const { doc } = await openClient(structuredClone(fixture));
    assert.equal(doc.querySelector("#app h1")?.textContent, fixture.data.outing.courseName);
    assert.equal(doc.getElementById("notice")?.hidden, true, doc.getElementById("notice")?.textContent ?? "");
    for (const input of doc.querySelectorAll("form.games input")) assert.equal((input as HTMLInputElement).disabled, true);
  });
});
