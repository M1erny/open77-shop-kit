#!/usr/bin/env node
// Fill the shelves: the layout says which products go on which shelf level, the model manifest says how big each
// pack is; this writes the pick map (every pack's place) that the OPEN//77 resource, Unreal, Roblox and the web
// viewer all read.
//
//   node core/tools/fill-shelves.mjs --layout shop/layout.json --manifest models/my-set/manifest.json \
//        [--catalogue shop/catalogue.json] [--out shop/pickmap.json]
//
// Without --catalogue the layout's product ids are model ids. Without --out the pick map goes to stdout.
import { readFileSync, writeFileSync } from "node:fs";
import { fillShelves, sizeLookup } from "./lib/shelves.mjs";

const args = process.argv.slice(2);
const opt = (name) => {
  const i = args.indexOf(name);
  return i >= 0 ? args[i + 1] : undefined;
};
if (!opt("--layout") || !opt("--manifest")) {
  console.error("usage: fill-shelves.mjs --layout <layout.json> --manifest <manifest.json> [--catalogue <catalogue.json>] [--out <pickmap.json>]");
  process.exit(2);
}
const read = (p) => JSON.parse(readFileSync(p, "utf8"));
const layout = read(opt("--layout"));
const manifest = read(opt("--manifest"));
const catalogue = opt("--catalogue") ? read(opt("--catalogue")) : undefined;

const { pickmap, warnings } = fillShelves(layout, sizeLookup(manifest, catalogue));
for (const w of warnings) console.error("warning: " + w);
// Short lists on one line, one facing per line: easy to read in a diff.
const text = "{\n" + Object.entries(pickmap).map(([key, value]) =>
  key === "facings"
    ? ` "facings": [\n${value.map((f) => "  " + JSON.stringify(f)).join(",\n")}\n ]`
    : ` ${JSON.stringify(key)}: ${JSON.stringify(value)}`).join(",\n") + "\n}\n";
if (opt("--out")) {
  writeFileSync(opt("--out"), text);
  console.error(`${opt("--out")}: ${pickmap.facings.length} facings of ${pickmap.products.length} products`);
} else process.stdout.write(text);
