#!/usr/bin/env node
// Static check and tests for the Roblox Luau code with the official Luau CLI (github.com/luau-lang/luau releases:
// luau, luau-analyze). Put them on PATH or set LUAU_DIR to their folder; nothing is downloaded or copied here.
//
//   LUAU_DIR=~/tools/luau node engines/roblox/tools/check-luau.mjs
//
// 1. luau-analyze every file. The CLI does not know Roblox's API, so it runs in nonstrict mode on a copy, and
//    Roblox's globals and types are filtered out; any other unknown global is a real typo.
// 2. Run tests/*.spec.luau, each with a small Vector3 / Color3 stand-in and the modules it needs in front of it.
import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { delimiter, dirname, join, relative } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const work = join(root, ".work", "luau");
const exe = (name) => {
  const file = process.platform === "win32" ? `${name}.exe` : name;
  const dirs = [process.env.LUAU_DIR, ...(process.env.PATH ?? "").split(delimiter)].filter(Boolean);
  const found = dirs.map((d) => join(d, file)).find((p) => existsSync(p));
  if (!found) {
    console.error(`no ${file}: put the Luau CLI on PATH or set LUAU_DIR (https://github.com/luau-lang/luau/releases)`);
    process.exit(2);
  }
  return found;
};
const ROBLOX_GLOBALS = new Set(["game", "workspace", "script", "Enum", "Instance", "Vector3", "Vector2", "CFrame", "Color3",
  "UDim", "UDim2", "TweenInfo", "RaycastParams", "OverlapParams", "Ray", "Rect", "Font", "BrickColor", "task", "tick", "time",
  "warn", "typeof", "settings", "UserSettings", "shared", "utf8", "debug"]);

function walk(dir) {
  return readdirSync(dir).flatMap((name) => {
    const path = join(dir, name);
    return statSync(path).isDirectory() ? walk(path) : path.endsWith(".luau") ? [path] : [];
  });
}

// ---- 1. analyze ---------------------------------------------------------------------------------------------------
rmSync(work, { recursive: true, force: true });
const sources = walk(join(root, "src"));
const copies = sources.map((src) => {
  const copy = join(work, "src", relative(join(root, "src"), src));
  mkdirSync(dirname(copy), { recursive: true });
  writeFileSync(copy, readFileSync(src, "utf8").replace(/^--!strict/m, "--!nonstrict"));
  return copy;
});
let output = "";
try {
  output = execFileSync(exe("luau-analyze"), copies, { encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] });
} catch (error) {
  output = `${error.stdout ?? ""}${error.stderr ?? ""}`;
}
const problems = output.split(/\r?\n/).filter(Boolean).filter((line) => {
  const global = line.match(/Unknown global '([^']+)'/);
  if (global) return !ROBLOX_GLOBALS.has(global[1]);
  if (/Unknown type '[A-Z][A-Za-z0-9]*(\.[A-Za-z0-9]+)?'/.test(line)) return false; // Roblox classes and enums
  if (/Unknown require|Cannot require|unsupported path/i.test(line)) return false; // script.Parent / ReplicatedStorage requires
  return true;
}).map((line) => line.replaceAll(join(work, "src"), "src"));
console.log(`luau-analyze: ${sources.length} files, ${problems.length} problem(s)`);
for (const p of problems) console.log("  " + p);

// ---- 2. specs ---------------------------------------------------------------------------------------------------
const read = (p) => readFileSync(join(root, p), "utf8");
const wrap = (name, path) => `local ${name} = (function()\n${read(path)}\nend)()\n`;
const prelude = read("tests/shim.luau");
const needs = {
  "ShelfPacking.spec.luau": wrap("ShelfPacking", "src/shared/ShopKit/ShelfPacking.luau"),
  "Pickmap.spec.luau": wrap("Pickmap", "src/shared/ShopKit/Pickmap.luau") + `local Pickmap_Data = (function()\n${read("src/shared/ShopKit/ShopPickmap.luau")}\nend)()\n`,
  "ProductLooks.spec.luau": wrap("ProductLooks", "src/shared/ShopKit/ProductLooks.luau"),
  "ModelLibrary.spec.luau": `local ModelLibrary = (function()\nlocal game = { GetService = function() return {} end }\n${read("src/server/ShopKit/ModelLibrary.luau")}\nend)()\n`,
};
let failures = 0;
mkdirSync(join(work, "specs"), { recursive: true });
for (const spec of readdirSync(join(root, "tests")).filter((f) => f.endsWith(".spec.luau"))) {
  const bundle = join(work, "specs", spec);
  writeFileSync(bundle, prelude + (needs[spec] ?? "") + read(`tests/${spec}`));
  try {
    process.stdout.write(execFileSync(exe("luau"), [bundle], { encoding: "utf8" }));
  } catch (error) {
    failures++;
    process.stdout.write(`${error.stdout ?? ""}${error.stderr ?? ""}`);
  }
}
if (problems.length || failures) {
  console.error(`\nLuau check failed (${problems.length} analyzer problem(s), ${failures} failing spec file(s))`);
  process.exit(1);
}
console.log("\nLuau check passed.");
