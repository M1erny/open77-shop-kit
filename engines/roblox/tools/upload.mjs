#!/usr/bin/env node
// Upload the shop's models to Roblox: each GLB as a Model and its picture as an Image, ids into roblox-assets.json.
// A DRY RUN unless you add --upload: it checks every file and lists what would be sent.
//
//   node engines/roblox/tools/upload.mjs --manifest models/my-set/manifest.json [--only id1,id2] [--upload]
//        [--assets engines/roblox/roblox-assets.json]
//
// Settings come from the environment or from engines/roblox/.roblox.local (KEY=value lines; git-ignored):
//   ROBLOX_API_KEY            an Open Cloud key with asset:read and asset:write (and asset-permissions:write to grant)
//   ROBLOX_UNIVERSE_ID        your experience: its owner becomes the creator (InsertService loads only the owner's
//                             assets), and the experience is granted their use
//   ROBLOX_CREATOR_USER_ID or ROBLOX_CREATOR_GROUP_ID   instead of deriving the owner from the universe
// The key is never printed. Then run tools/make-bank.mjs to put the ids into ModelBank.luau.
import { existsSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { plan, Stop, upload } from "./lib/upload-core.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2);
const opt = (name, fallback) => {
  const i = args.indexOf(name);
  return i >= 0 ? args[i + 1] : fallback;
};
const manifestPath = opt("--manifest");
if (!manifestPath) {
  console.error("usage: upload.mjs --manifest <manifest.json> [--only id1,id2] [--upload] [--assets <roblox-assets.json>]");
  process.exit(2);
}
const assetsPath = resolve(opt("--assets", join(here, "..", "roblox-assets.json")));
const manifest = JSON.parse(readFileSync(manifestPath, "utf8"));
const assets = existsSync(assetsPath) ? JSON.parse(readFileSync(assetsPath, "utf8")) : { note: "Roblox ids of the shop's models, kept by tools/upload.mjs.", models: {} };
assets.models ??= {};
const only = (opt("--only", "") || "").split(",").filter(Boolean);
for (const id of only) if (!manifest.products.some((m) => m.id === id)) throw new Error(`no model ${id} in the manifest`);

const rows = plan(manifest, manifestPath, assets, only);
for (const r of rows) {
  const size = r.bytes ? `${(r.bytes / 1024).toFixed(0)} KB` : "";
  const pic = r.picture ? `picture ${r.picture.mimeType.slice(6)} ${(r.picture.bytes.length / 1024).toFixed(0)} KB` : "";
  console.log(`${r.action.padEnd(8)} ${r.id.padEnd(32)} ${size.padStart(8)}  ${pic}${r.problems.length ? "  PROBLEM: " + r.problems.join("; ") : ""}`);
}
const todo = rows.filter((r) => r.action === "upload");
const bad = todo.filter((r) => r.problems.length);
console.log(`\n${todo.length} to upload (${todo.length * 2} assets), ${rows.filter((r) => r.action === "keep").length} already there, ${rows.filter((r) => r.action === "withheld").length} withheld.`);
if (!args.includes("--upload")) {
  console.log(bad.length ? `Fix the ${bad.length} problem(s) above first.` : "Dry run: nothing was sent. Add --upload to send them.");
  process.exit(bad.length ? 1 : 0);
}
if (!todo.length) process.exit(0);

const local = join(here, "..", ".roblox.local");
const env = { ...(existsSync(local) ? Object.fromEntries(readFileSync(local, "utf8").replace(/^﻿/, "").split(/\r?\n/)
  .filter((l) => /^[A-Z_]+=/.test(l)).map((l) => [l.slice(0, l.indexOf("=")), l.slice(l.indexOf("=") + 1).trim()])) : {}), ...process.env };
const apiKey = env.ROBLOX_API_KEY;
if (!apiKey) throw new Error("No ROBLOX_API_KEY (environment or engines/roblox/.roblox.local)");
let creator = env.ROBLOX_CREATOR_GROUP_ID ? { groupId: env.ROBLOX_CREATOR_GROUP_ID } : env.ROBLOX_CREATOR_USER_ID ? { userId: env.ROBLOX_CREATOR_USER_ID } : null;
if (!creator && env.ROBLOX_UNIVERSE_ID) {
  const game = await (await fetch(`https://games.roblox.com/v1/games?universeIds=${encodeURIComponent(env.ROBLOX_UNIVERSE_ID)}`)).json();
  const owner = game.data?.[0]?.creator;
  if (owner?.type === "User") creator = { userId: String(owner.id) };
  if (owner?.type === "Group") creator = { groupId: String(owner.id) };
}
if (!creator || !/^\d+$/.test(creator.userId ?? creator.groupId)) throw new Error("Cannot tell who owns the assets: set ROBLOX_UNIVERSE_ID or ROBLOX_CREATOR_USER_ID / ROBLOX_CREATOR_GROUP_ID");

const save = (a) => {
  writeFileSync(assetsPath + ".tmp", JSON.stringify(a, null, 1) + "\n");
  renameSync(assetsPath + ".tmp", assetsPath);
};
try {
  const sent = await upload(rows, assets, { apiKey, creator, fetch, save, universeId: env.ROBLOX_UNIVERSE_ID });
  console.log(`Uploaded ${sent.length} asset(s). Next: node engines/roblox/tools/make-bank.mjs --manifest ${manifestPath}`);
} catch (e) {
  console.error(e instanceof Stop ? `STOP: ${e.message}` : e);
  process.exit(1);
}
