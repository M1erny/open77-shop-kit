#!/usr/bin/env node
// Check a shop's files before an engine reads them: each against its schema, then against each other.
//
//   node core/tools/check-shop.mjs [--manifest models/my-set/manifest.json] [--catalogue shop/catalogue.json]
//        [--layout shop/layout.json] [--pickmap shop/pickmap.json] [--files]
//
// --files also opens every model file the manifest names: it must exist, be a glTF 2.0 binary, and match the
// manifest's bytes and sha256 when they are given. Exit status 1 when anything is wrong (warnings do not fail).
import { createHash } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { validate } from "./lib/schema.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2);
const opt = (name) => {
  const i = args.indexOf(name);
  return i >= 0 ? args[i + 1] : undefined;
};
const kinds = { manifest: "model-manifest", catalogue: "catalogue", layout: "layout", pickmap: "pickmap" };
const docs = {};
const errors = [];
const warnings = [];

for (const [kind, schemaName] of Object.entries(kinds)) {
  const path = opt("--" + kind);
  if (!path) continue;
  let doc;
  try {
    doc = JSON.parse(readFileSync(path, "utf8"));
  } catch (e) {
    errors.push(`${path}: ${e.message}`);
    continue;
  }
  const schema = JSON.parse(readFileSync(join(here, "..", "schemas", `${schemaName}.schema.json`), "utf8"));
  const problems = validate(schema, doc);
  errors.push(...problems.slice(0, 25).map((p) => `${path}: ${p}`));
  if (problems.length > 25) errors.push(`${path}: ... and ${problems.length - 25} more`);
  docs[kind] = { path, doc };
}
if (!Object.keys(docs).length && !errors.length) {
  console.error("usage: check-shop.mjs [--manifest f] [--catalogue f] [--layout f] [--pickmap f] [--files]");
  process.exit(2);
}

const dupes = (ids, what) => {
  const seen = new Set();
  for (const id of ids) {
    if (seen.has(id)) errors.push(`${what}: "${id}" twice`);
    seen.add(id);
  }
  return seen;
};

const m = docs.manifest?.doc;
const c = docs.catalogue?.doc;
const l = docs.layout?.doc;
const p = docs.pickmap?.doc;
const modelIds = m ? dupes((m.products ?? []).map((e) => e.id), "manifest") : null;
if (m && m.count !== undefined && m.count !== (m.products ?? []).length) errors.push(`manifest: count is ${m.count}, products has ${m.products.length}`);

let productIds = null;
if (c) {
  productIds = dupes(c.products.map((e) => e.id), "catalogue products");
  const categories = dupes(c.categories.map((e) => e.id), "catalogue categories");
  const adult = new Set(c.categories.filter((e) => e.ageRestricted).map((e) => e.id));
  const models = new Map((m?.products ?? []).map((e) => [e.id, e]));
  for (const e of c.products) {
    if (!categories.has(e.category)) errors.push(`catalogue: ${e.id} is in category "${e.category}", which is not listed`);
    // A product without "model" is drawn with the model of its own id.
    const modelId = e.model ?? e.id;
    if (modelIds && !modelIds.has(modelId)) {
      if (e.model) errors.push(`catalogue: ${e.id} names model "${e.model}", which is not in the manifest`);
      else warnings.push(`catalogue: no model "${e.id}" in the manifest: engines draw a plain stand-in`);
    }
    const restricted = e.ageRestricted === true || e.age18 === true || adult.has(e.category);
    if (models.get(modelId)?.age_18 && !restricted) errors.push(`catalogue: ${e.id} uses an 18+ model but is not age-restricted`);
  }
}
const known = productIds ?? modelIds;
if (l && known) {
  for (const shelf of l.shelves ?? []) {
    shelf.levels.forEach((level, i) => {
      for (const item of level.products) if (!known.has(item.product)) errors.push(`layout: shelf ${shelf.id} level ${i + 1} names "${item.product}", which is unknown`);
    });
  }
}
if (p) {
  if (known) for (const id of p.products) if (!known.has(id)) errors.push(`pickmap: product "${id}" is unknown`);
  if (p.models && p.models.length !== p.products.length) errors.push(`pickmap: models has ${p.models.length} entries, products ${p.products.length}`);
  if (p.models && modelIds) for (const id of p.models) if (!modelIds.has(id)) errors.push(`pickmap: model "${id}" is not in the manifest`);
  p.facings.forEach((f, i) => {
    if (f[0] > p.products.length) errors.push(`pickmap: facing ${i} points at product ${f[0]}, there are ${p.products.length}`);
  });
  const values = p.facings.length * 9;
  if (values > 768) warnings.push(`pickmap: ${p.facings.length} facings (${values} values): an OPEN//77 client drops frames over 1,024 values, so send it in parts (e.g. the facings near a player)`);
}

if (m && args.includes("--files")) {
  const base = dirname(docs.manifest.path);
  for (const e of m.products) {
    const file = join(base, e.file);
    if (!existsSync(file)) {
      errors.push(`manifest: ${e.id}: no file ${e.file}`);
      continue;
    }
    const bytes = readFileSync(file);
    if (bytes.subarray(0, 4).toString("latin1") !== "glTF" || bytes.readUInt32LE(4) !== 2) errors.push(`manifest: ${e.id}: ${e.file} is not a glTF 2.0 binary`);
    if (e.bytes !== undefined && e.bytes !== bytes.length) errors.push(`manifest: ${e.id}: ${bytes.length} bytes, the manifest says ${e.bytes}`);
    if (e.sha256 && createHash("sha256").update(bytes).digest("hex") !== e.sha256) errors.push(`manifest: ${e.id}: sha256 differs from the manifest`);
    if (e.picture && !existsSync(join(base, e.picture))) errors.push(`manifest: ${e.id}: no picture ${e.picture}`);
  }
}

for (const w of warnings.slice(0, 20)) console.log("warning: " + w);
if (warnings.length > 20) console.log(`warning: ... and ${warnings.length - 20} more`);
for (const e of errors) console.log("ERROR: " + e);
const summary = Object.entries(docs).map(([k, v]) => `${k} ${v.path}`).join(", ");
console.log(errors.length ? `\n${errors.length} problem(s) in ${summary}` : `\nOK: ${summary}`);
process.exit(errors.length ? 1 : 0);
