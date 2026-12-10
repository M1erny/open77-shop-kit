// node --test engines/web/test/   (no browser, no three.js)
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { boards, bounds, byModel, nameOf, placements, toThree } from "../src/shop.js";

const pickmap = JSON.parse(readFileSync(new URL("../../../core/examples/corner24/pickmap.json", import.meta.url), "utf8"));
const near = (a, b) => Math.abs(a - b) < 1e-9;

test("store-local to three.js: Y up, into the shop is -Z", () => {
  assert.deepEqual(toThree(1, 2, 3), [1, 3, -2]);
});

test("a pack stands on its base, with the pick map's yaw", () => {
  const [p] = placements({ products: ["a"], facings: [[1, 1, 2, 0.5, 0.05, 0.02, 0.1, 90, 1]] });
  assert.deepEqual(p.base, [1, 0.4, -2]);
  assert.ok(near(p.yaw, Math.PI / 2));
  assert.deepEqual(p.size, [0.1, 0.2, 0.04]);
  // a GLB's front (+Z) turned by yaw about +Y: (sin, 0, cos) = (1, 0, 0): store +X, where a yaw-90 shelf faces
  assert.ok(near(Math.sin(p.yaw), 1) && near(Math.cos(p.yaw), 0));
});

test("the demo pick map: every facing placed, one draw per model, boards under all", () => {
  const list = placements(pickmap);
  assert.equal(list.length, pickmap.facings.length);
  assert.equal(byModel(list).size, pickmap.products.length);
  assert.equal(boards(list).length, list.length);
  const b = bounds(list);
  assert.ok(b.min[1] >= 0 && b.max[1] < 2.5, "goods between the floor and 2.5 m");
  assert.ok(b.max[2] <= 0, "all inside the shop (store y >= 0 is three.js z <= 0)");
});

test("names in the reader's language", () => {
  assert.equal(nameOf({ id: "x", name: { en: "Water", pl: "Woda" } }, "pl"), "Woda");
  assert.equal(nameOf({ id: "x", name: "Water" }), "Water");
  assert.equal(nameOf({ id: "x" }), "x");
});
