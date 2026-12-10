// The shop's data in three.js terms. Plain functions without three.js, so they are tested in Node (test/).
//
// Store-local metres (+X right seen from the street, +Y into the shop, +Z up) become three.js metres with Y up:
// (x, y, z) -> (x, z, -y). That turn has no mirror, so a pack's yaw is the same angle about three.js's +Y, and a
// GLB's printed front (+Z) faces store-local -Y at yaw 0, as the pick map says.

/** store-local point -> three.js [x, y, z] */
export const toThree = (x, y, z) => [x, z, -y];

/**
 * Every facing of the pick map as a placement: { product, model, base: [x, y, z] (the middle of the pack's base),
 * yaw (radians about +Y), size: [w, h, d] (metres) }.
 */
export function placements(pickmap) {
  const models = pickmap.models ?? pickmap.products;
  return pickmap.facings.map(([index, x, y, z, hx, hy, hz, yaw]) => ({
    product: pickmap.products[index - 1],
    model: models[index - 1],
    base: toThree(x, y, z - hz),
    yaw: (yaw * Math.PI) / 180,
    size: [2 * hx, 2 * hz, 2 * hy],
  }));
}

/** Placements grouped by model id: one instanced draw per model. */
export function byModel(list) {
  const groups = new Map();
  for (const p of list) {
    if (!groups.has(p.model)) groups.set(p.model, []);
    groups.get(p.model).push(p);
  }
  return groups;
}

/** The shelf boards under the packs: one thin board per facing, a little wider and deeper, so a row reads as one board. */
export function boards(list, { margin = 0.012, depth = 0.08, thickness = 0.02 } = {}) {
  return list.map((p) => ({
    centre: [p.base[0], p.base[1] - thickness / 2, p.base[2]],
    yaw: p.yaw,
    size: [p.size[0] + 2 * margin, thickness, p.size[2] + depth],
  }));
}

/** The box around every placement (three.js metres), to aim the camera. */
export function bounds(list) {
  const lo = [Infinity, Infinity, Infinity];
  const hi = [-Infinity, -Infinity, -Infinity];
  for (const p of list) {
    const r = Math.hypot(p.size[0], p.size[2]) / 2;
    for (let i = 0; i < 3; i++) {
      const top = i === 1 ? p.base[1] + p.size[1] : p.base[i] + r;
      const bottom = i === 1 ? p.base[1] : p.base[i] - r;
      lo[i] = Math.min(lo[i], bottom);
      hi[i] = Math.max(hi[i], top);
    }
  }
  return { min: lo, max: hi, centre: lo.map((v, i) => (v + hi[i]) / 2) };
}

/** A manifest entry's display name in the reader's language. */
export function nameOf(entry, lang = "en") {
  const n = entry?.name;
  if (!n) return entry?.id ?? "";
  return typeof n === "string" ? n : n[lang] ?? n.en ?? Object.values(n)[0];
}
