// Shelves to a pick map: every pack on every shelf level, placed from the layout and the models' sizes.
// Plain JavaScript with no dependencies, so the CLI (fill-shelves.mjs) and the web viewer share it.
//
// Store-local metres: +X right seen from the street, +Y into the shop, +Z up.
// Pack yaw: 0 = the printed front faces -Y; counter-clockwise seen from above.

const round = (v) => Math.round(v * 1000) / 1000;

/** The pack's own x axis (left to right as a shopper sees it) and the way its front faces, for a yaw in degrees. */
export function axes(yawDeg) {
  const t = (yawDeg * Math.PI) / 180;
  return { along: [Math.cos(t), Math.sin(t)], front: [Math.sin(t), -Math.cos(t)] };
}

/** 1 +X, 2 -X, 3 +Y, 4 -Y: the side a shelf facing this way looks out to. */
export function outSide(yawDeg) {
  const [fx, fy] = axes(yawDeg).front;
  if (Math.abs(fx) > Math.abs(fy)) return fx > 0 ? 1 : 2;
  return fy > 0 ? 3 : 4;
}

function normYaw(y) {
  let v = ((y % 360) + 360) % 360;
  if (v > 180) v -= 360;
  return round(v);
}

/**
 * How many facings each entry of one level gets. Entries with `facings` keep them (cut from the end when they
 * do not fit); the others share what is left, one more each in turn while it fits.
 */
export function plan(entries, width, gap) {
  const used = (list) => list.reduce((s, e) => s + e.n * e.w, 0) + Math.max(0, list.reduce((s, e) => s + e.n, 0) - 1) * gap;
  const list = entries.map((e) => ({ ...e, n: e.facings ?? 1 }));
  const warnings = [];
  while (list.length && used(list) > width + 1e-9) {
    const last = [...list].reverse().find((e) => e.n > 0);
    if (!last) break;
    last.n -= 1;
    if (last.n === 0) warnings.push(`${last.product}: no room left on the level`);
  }
  for (let grew = true; grew; ) {
    grew = false;
    for (const e of list) {
      if (e.facings !== undefined || e.n === 0) continue;
      e.n += 1;
      if (used(list) <= width + 1e-9) grew = true;
      else e.n -= 1;
    }
  }
  return { list: list.filter((e) => e.n > 0), used: used(list), warnings };
}

/**
 * layout: the layout document; sizeOf(productId) answers { dims: [W, D, H], model } or null.
 * Answers { pickmap, warnings }.
 */
export function fillShelves(layout, sizeOf) {
  const products = [];
  const models = [];
  const index = new Map();
  const facings = [];
  const warnings = [];
  for (const shelf of layout.shelves ?? []) {
    const { along, front } = axes(shelf.yaw);
    const inward = [-front[0], -front[1]];
    const inset = shelf.inset ?? 0.02;
    const gap = shelf.gap ?? 0.01;
    shelf.levels.forEach((level, li) => {
      const entries = [];
      for (const item of level.products) {
        const size = sizeOf(item.product);
        if (!size) {
          warnings.push(`${shelf.id} level ${li + 1}: ${item.product} has no model size: left out`);
          continue;
        }
        const [w, d, h] = size.dims;
        if (level.clear !== undefined && h > level.clear) {
          warnings.push(`${shelf.id} level ${li + 1}: ${item.product} is ${h} m tall, the level has ${level.clear} m: left out`);
          continue;
        }
        if (d > shelf.depth - inset) warnings.push(`${shelf.id} level ${li + 1}: ${item.product} is deeper than the shelf`);
        entries.push({ product: item.product, model: size.model, facings: item.facings, w, d, h });
      }
      const { list, used, warnings: own } = plan(entries, shelf.width, gap);
      warnings.push(...own.map((w) => `${shelf.id} level ${li + 1}: ${w}`));
      const count = list.reduce((s, e) => s + e.n, 0);
      if (!count) return;
      // What is left over is spread evenly, so a level looks stocked from end to end.
      const pad = (shelf.width - used) / (count + 1);
      let x = -shelf.width / 2 + pad;
      for (const e of list) {
        if (!index.has(e.product)) {
          index.set(e.product, products.length + 1);
          products.push(e.product);
          models.push(e.model ?? e.product);
        }
        for (let k = 0; k < e.n; k++) {
          const a = x + e.w / 2;
          const back = inset + e.d / 2;
          facings.push([
            index.get(e.product),
            round(shelf.position[0] + along[0] * a + inward[0] * back),
            round(shelf.position[1] + along[1] * a + inward[1] * back),
            round(shelf.position[2] + level.z + e.h / 2),
            round(e.w / 2), round(e.d / 2), round(e.h / 2),
            normYaw(shelf.yaw),
            outSide(shelf.yaw),
          ]);
          x += e.w + gap + pad;
        }
      }
    });
  }
  const pickmap = {
    version: 1,
    notes: "Written by core/tools/fill-shelves.mjs from the layout's shelves and the models' sizes. Store-local metres.",
    fields: ["product", "x", "y", "z", "hx", "hy", "hz", "yaw", "out"],
    products,
    models,
    facings,
  };
  return { pickmap, warnings };
}

/** Index a manifest and an optional catalogue: product id (catalogue id, or model id when there is no catalogue) -> { dims, model }. */
export function sizeLookup(manifest, catalogue) {
  const byModel = new Map((manifest.products ?? []).map((m) => [m.id, m]));
  const byProduct = new Map((catalogue?.products ?? []).map((p) => [p.id, p]));
  return (id) => {
    const product = byProduct.get(id);
    const modelId = product ? product.model ?? product.id : id;
    const model = modelId ? byModel.get(modelId) : undefined;
    return model ? { dims: model.dims, model: model.id } : null;
  };
}
