// node --test engines/roblox/tests/   (from the kit's root; needs the stand-ins: python3 core/tools/make-stand-ins.py ...)
// The upload gates against a pretend Open Cloud: nothing real is ever called.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, rmSync } from "node:fs";
import { dirname, join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { plan, Stop, upload } from "../tools/lib/upload-core.mjs";

const kit = join(dirname(fileURLToPath(import.meta.url)), "..", "..", "..");
const work = join(kit, "engines", "roblox", ".work", "test");
rmSync(work, { recursive: true, force: true });
mkdirSync(work, { recursive: true });
execFileSync("python3", [join(kit, "core/tools/make-stand-ins.py"), join(kit, "core/examples/corner24/stand-ins.json"), join(work, "stand-ins")]);
const manifestPath = join(work, "stand-ins", "manifest.json");
const manifest = JSON.parse(readFileSync(manifestPath, "utf8"));
const KEY = "test-key-never-shown";

/** A pretend Open Cloud. moderation(id) -> state; fail: { at: n, status } makes the n-th request answer that status. */
function cloud({ moderation = () => "Approved", fail } = {}) {
  const calls = [];
  let next = 1000;
  const fetch = async (url, init = {}) => {
    calls.push({ url, method: init.method ?? "GET", key: init.headers?.["x-api-key"] });
    if (fail && calls.length === fail.at) return new Response(`nope ${KEY}`, { status: fail.status });
    if (url.endsWith("/assets/v1/assets") && init.method === "POST") {
      const request = JSON.parse(init.body.get("request"));
      return Response.json({ path: `operations/op${next}`, done: false, type: request.assetType });
    }
    if (url.includes("/operations/op")) return Response.json({ done: true, response: { assetId: String(next++) } });
    const m = url.match(/\/assets\/(\d+)$/);
    if (m) return Response.json({ assetType: "x", moderationResult: { moderationState: moderation(m[1]) } });
    if (url.includes("asset-permissions")) return Response.json({ successAssetIds: [] });
    return new Response("unexpected", { status: 500 });
  };
  return { fetch, calls };
}

const options = (c, saves) => ({ apiKey: KEY, creator: { userId: "42" }, fetch: c.fetch, sleep: async () => {}, log: () => {}, save: (a) => saves.push(structuredClone(a)) });

test("the plan: every stand-in has a picture and needs uploading", () => {
  const rows = plan(manifest, manifestPath, { models: {} });
  assert.equal(rows.length, 16);
  assert.ok(rows.every((r) => r.action === "upload" && !r.problems.length && r.picture.mimeType === "image/png"));
});

test("two assets per model, ids saved as they come, picture before mesh", async () => {
  const c = cloud();
  const saves = [];
  const assets = { models: {} };
  const rows = plan(manifest, manifestPath, assets, ["water_still", "cola_soda"]);
  const sent = await upload(rows, assets, options(c, saves));
  assert.equal(sent.length, 4);
  assert.deepEqual(Object.keys(assets.models), ["water_still", "cola_soda"]);
  assert.match(assets.models.water_still.picture, /^\d+$/);
  assert.match(assets.models.water_still.mesh, /^\d+$/);
  assert.equal(assets.models.water_still.moderation.mesh, "Approved");
  assert.ok(saves.length >= 8, "saved after every step");
  assert.ok(c.calls.every((x) => x.key === KEY));
  // a second plan keeps them: nothing to send twice
  assert.ok(plan(manifest, manifestPath, assets, ["water_still", "cola_soda"]).every((r) => r.action === "keep"));
});

test("a rejected picture stops everything and withholds the model for good", async () => {
  const c = cloud({ moderation: () => "Rejected" });
  const assets = { models: {} };
  const rows = plan(manifest, manifestPath, assets);
  await assert.rejects(upload(rows, assets, options(c, [])), (e) => e instanceof Stop && /rejected its picture/.test(e.message));
  assert.equal(Object.keys(assets.models).length, 1, "nothing after the rejected one");
  const first = Object.keys(assets.models)[0];
  assert.equal(assets.models[first].withheld, "picture rejected");
  assert.equal(c.calls.filter((x) => x.method === "POST").length, 1, "the mesh was never sent");
  const again = plan(manifest, manifestPath, assets);
  assert.equal(again.find((r) => r.id === first).action, "withheld");
  const before = c.calls.length;
  await upload(again.filter((r) => r.id === first), assets, options(c, []));
  assert.equal(c.calls.length, before, "a withheld model is never sent again");
});

test("a rejected mesh stops too", async () => {
  let n = 0;
  const c = cloud({ moderation: () => (++n === 2 ? "Rejected" : "Approved") });
  const assets = { models: {} };
  await assert.rejects(upload(plan(manifest, manifestPath, assets), assets, options(c, [])), /rejected the model/);
  assert.equal(Object.values(assets.models)[0].withheld, "model rejected");
});

test("rate limit and HTTP errors stop at once, with no retry and no key in the message", async () => {
  for (const status of [429, 500, 403]) {
    const c = cloud({ fail: { at: 1, status } });
    const assets = { models: {} };
    await assert.rejects(upload(plan(manifest, manifestPath, assets), assets, options(c, [])), (e) => {
      assert.ok(e instanceof Stop);
      assert.ok(!e.message.includes(KEY), "the key never shows");
      return true;
    });
    assert.equal(c.calls.length, 1, `HTTP ${status}: one request, no retry`);
  }
});

test("a broken file stops before anything is sent", async () => {
  const c = cloud();
  const assets = { models: {} };
  const rows = plan(manifest, manifestPath, assets, ["water_still"]);
  rows[0].problems.push("no embedded JPEG or PNG picture");
  await assert.rejects(upload(rows, assets, options(c, [])), /fix it first/);
  assert.equal(c.calls.length, 0);
});

test("the CLI is a dry run unless told otherwise", () => {
  const out = execFileSync("node", [join(kit, "engines/roblox/tools/upload.mjs"), "--manifest", manifestPath, "--assets", join(work, "assets.json")],
    { encoding: "utf8", env: { PATH: process.env.PATH } });
  assert.match(out, /16 to upload \(32 assets\)/);
  assert.match(out, /Dry run: nothing was sent/);
  assert.ok(!existsSync(join(work, "assets.json")), "a dry run writes nothing");
});

test("make-bank keeps ids only for the GLB that was uploaded", () => {
  const assetsPath = join(work, "bank-assets.json");
  const sha = (id) => plan(manifest, manifestPath, { models: {} }, [id])[0].sha256;
  const assets = { models: { water_still: { sha256: sha("water_still"), mesh: "111", picture: "222" }, cola_soda: { sha256: "0".repeat(64), mesh: "333", picture: "444" } } };
  execFileSync("node", ["-e", `require("fs").writeFileSync(${JSON.stringify(assetsPath)}, ${JSON.stringify(JSON.stringify(assets))})`]);
  const outDir = join(work, "bank");
  mkdirSync(outDir, { recursive: true });
  execFileSync("node", [join(kit, "engines/roblox/tools/make-bank.mjs"), "--manifest", manifestPath, "--assets", assetsPath, "--out", outDir,
    "--pickmap", join(kit, "core/examples/corner24/pickmap.json")]);
  const bank = readFileSync(join(outDir, "ModelBank.luau"), "utf8");
  assert.match(bank, /\["water_still"\] = \{ mesh = "111", picture = "222"/);
  assert.match(bank, /\["cola_soda"\] = \{ mesh = "", picture = ""/, "a changed model loses its ids");
  assert.match(readFileSync(join(outDir, "ShopPickmap.luau"), "utf8"), /facings = \{/);
});
