// Uploading the shop's models to Roblox (Open Cloud Assets API), with the gates the kit keeps:
//
//  - Nothing is sent unless asked (`send: true`); a dry run checks every file and says what would go.
//  - Mesh and picture are two assets: the GLB as a Model, its colour picture as an Image.
//  - Every id is saved the moment it exists, so a rerun never uploads the same file twice.
//  - Each new asset's moderation is read back. Rejected: the model is marked withheld, everything stops, and a
//    withheld model is never uploaded again (look at why first; do not send a variant to see what passes).
//  - Nothing is retried: an HTTP error or Roblox's rate limit (429) stops the run. Run it again later.
//  - The API key is never printed, logged or put in an error message.
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { pictureOf, readGlb, sha256 } from "./glb.mjs";

const BASE = "https://apis.roblox.com/assets/v1";
export const MAX_MODEL_BYTES = 20 * 1024 * 1024;
export const MAX_PICTURE_BYTES = 5 * 1024 * 1024;

export class Stop extends Error {}

/** Which models need uploading, and anything wrong with their files. */
export function plan(manifest, manifestPath, assets, only = []) {
  const rows = [];
  for (const m of manifest.products) {
    if (only.length && !only.includes(m.id)) continue;
    const row = { id: m.id, file: join(dirname(manifestPath), m.file), problems: [] };
    const a = assets.models[m.id];
    let bytes;
    try {
      bytes = readFileSync(row.file);
    } catch {
      row.problems.push("no file");
      rows.push(row);
      continue;
    }
    row.sha256 = sha256(bytes);
    row.bytes = bytes.length;
    if (a?.withheld) {
      row.action = "withheld";
      row.problems.push(`withheld after moderation (${a.withheld}): never uploaded again`);
    } else if (a && a.sha256 === row.sha256 && a.mesh && a.picture !== undefined) {
      row.action = "keep";
    } else {
      row.action = "upload";
    }
    try {
      const glb = readGlb(bytes);
      row.picture = pictureOf(glb);
      if (!row.picture) row.problems.push("no embedded JPEG or PNG picture");
      else if (row.picture.bytes.length > MAX_PICTURE_BYTES) row.problems.push("picture over 5 MB");
    } catch (e) {
      row.problems.push(e.message);
    }
    if (bytes.length > MAX_MODEL_BYTES) row.problems.push("GLB over 20 MB");
    rows.push(row);
  }
  return rows;
}

const displayName = (name) => name.replace(/[^\p{L}\p{N} .,%&'()+-]/gu, " ").replace(/\s+/g, " ").trim().slice(0, 50) || "Product";

/**
 * Upload what `plan` marked. options: { apiKey, creator: { userId } | { groupId }, fetch, sleep, log, save(assets),
 * namePrefix, universeId? }. Throws Stop (a gate closed) or Error; whatever was uploaded is already saved.
 */
export async function upload(rows, assets, options) {
  const { apiKey, creator, fetch, sleep = (ms) => new Promise((r) => setTimeout(r, ms)), log = console.log, save } = options;
  const prefix = options.namePrefix ?? "Shop";
  const headers = { "x-api-key": apiKey };
  const sent = [];

  async function call(url, init, what) {
    const res = await fetch(url, init);
    if (res.status === 429) throw new Stop(`Roblox's rate limit while ${what}: stopped. Run it again later; uploaded ids are kept.`);
    if (!res.ok) {
      const text = (await res.text().catch(() => "")).slice(0, 300).replaceAll(apiKey, "[key]");
      throw new Stop(`${what}: HTTP ${res.status} ${text}: stopped, nothing retried.`);
    }
    return res.json();
  }

  async function create(kind, bytes, mime, filename, name, description) {
    const form = new FormData();
    form.append("request", JSON.stringify({ assetType: kind, displayName: displayName(name), description, creationContext: { creator } }));
    form.append("fileContent", new Blob([new Uint8Array(bytes)], { type: mime }), filename);
    let op = await call(`${BASE}/assets`, { method: "POST", headers, body: form, signal: AbortSignal.timeout(120_000) }, `uploading ${filename}`);
    for (let delay = 1000, waited = 0; !op.done; waited += delay, delay = Math.min(5000, Math.round(delay * 1.5))) {
      if (waited > 180_000 || !/^operations\/[\w-]+$/.test(op.path ?? "")) throw new Stop(`${filename}: Roblox did not finish processing it in time: stopped (check Creator Hub before running again).`);
      await sleep(delay);
      op = await call(`${BASE}/${op.path}`, { headers, signal: AbortSignal.timeout(15_000) }, `waiting for ${filename}`);
    }
    if (op.error) throw new Stop(`${filename}: Roblox could not process it: ${op.error.message ?? op.error.code}: stopped.`);
    const id = String(op.response?.assetId ?? "");
    if (!/^\d+$/.test(id)) throw new Stop(`${filename}: Roblox finished without an asset id: stopped.`);
    return id;
  }

  async function moderation(id, what) {
    const info = await call(`${BASE}/assets/${id}`, { headers, signal: AbortSignal.timeout(15_000) }, `reading ${what}'s moderation`);
    return info.moderationResult?.moderationState ?? "Unknown";
  }

  for (const row of rows) {
    if (row.action !== "upload") continue;
    if (row.problems.length) throw new Stop(`${row.id}: ${row.problems.join("; ")}: fix it first (nothing was sent for it).`);
    const entry = (assets.models[row.id] = { sha256: row.sha256, mesh: "", picture: "", moderation: {} });
    const ext = row.picture.mimeType === "image/png" ? "png" : "jpg";

    entry.picture = await create("Image", row.picture.bytes, row.picture.mimeType, `${row.id}.${ext}`, `${prefix} ${row.id} picture`,
      "A product's colour picture for an in-game shop (open77-shop-kit).");
    save(assets);
    sent.push(entry.picture);
    entry.moderation.picture = await moderation(entry.picture, `${row.id}'s picture`);
    save(assets);
    if (entry.moderation.picture === "Rejected") {
      entry.withheld = "picture rejected";
      save(assets);
      throw new Stop(`${row.id}: Roblox rejected its picture (${entry.picture}). Stopped. Look at why before uploading anything else; this model is now withheld.`);
    }

    const glb = readFileSync(row.file);
    entry.mesh = await create("Model", glb, "model/gltf-binary", `${row.id}.glb`, `${prefix} ${row.id}`,
      "A product model for an in-game shop (open77-shop-kit). Its picture is a separate Image asset.");
    save(assets);
    sent.push(entry.mesh);
    entry.moderation.mesh = await moderation(entry.mesh, row.id);
    save(assets);
    if (entry.moderation.mesh === "Rejected") {
      entry.withheld = "model rejected";
      save(assets);
      throw new Stop(`${row.id}: Roblox rejected the model (${entry.mesh}). Stopped. Look at why before uploading anything else; this model is now withheld.`);
    }
    log(`${row.id}: model ${entry.mesh} (${entry.moderation.mesh}), picture ${entry.picture} (${entry.moderation.picture})`);
    await sleep(2000);
  }

  if (sent.length && options.universeId) {
    // Let this game use the new assets; their own visibility is not changed.
    for (let i = 0; i < sent.length; i += 20) {
      const batch = sent.slice(i, i + 20);
      await call("https://apis.roblox.com/asset-permissions-api/v1/assets/permissions", {
        method: "PATCH", headers: { ...headers, "Content-Type": "application/json" },
        body: JSON.stringify({ subjectType: "Universe", subjectId: String(options.universeId), action: "Use", requests: batch.map((id) => ({ assetId: Number(id) })) }),
        signal: AbortSignal.timeout(15_000),
      }, "granting the game use of the assets");
    }
    log(`Granted game ${options.universeId} the use of ${sent.length} asset(s).`);
  }
  return sent;
}
