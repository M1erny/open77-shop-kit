// The viewer reads shop/manifest.json, shop/pickmap.json and the models the manifest names. This plugin serves them
// from your files while you work (npm run dev) and copies them into dist/shop/ when you build.
//   SHOP_MANIFEST  the model manifest (default: the demo's stand-ins, core/.build/stand-ins/manifest.json)
//   SHOP_PICKMAP   the pick map       (default: core/examples/corner24/pickmap.json)
import { existsSync, readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { defineConfig } from "vite";

const kit = resolve(import.meta.dirname, "..", "..");
const manifestPath = resolve(process.env.SHOP_MANIFEST ?? resolve(kit, "core/.build/stand-ins/manifest.json"));
const pickmapPath = resolve(process.env.SHOP_PICKMAP ?? resolve(kit, "core/examples/corner24/pickmap.json"));

function shopFiles() {
  if (!existsSync(manifestPath)) {
    throw new Error(`no model manifest at ${manifestPath}: run python3 core/tools/make-stand-ins.py core/examples/corner24/stand-ins.json core/.build/stand-ins, or set SHOP_MANIFEST`);
  }
  const manifest = JSON.parse(readFileSync(manifestPath, "utf8"));
  const files = new Map([["manifest.json", manifestPath], ["pickmap.json", pickmapPath]]);
  for (const m of manifest.products) {
    const file = resolve(dirname(manifestPath), m.file);
    if (existsSync(file) && !m.file.includes("..")) files.set(m.file, file);
  }
  return files;
}

export default defineConfig({
  base: "./",
  build: { chunkSizeWarningLimit: 800 }, // three.js alone is about 600 kB
  plugins: [{
    name: "shop-files",
    configureServer(server) {
      const files = shopFiles();
      server.middlewares.use((req, res, next) => {
        const path = decodeURIComponent((req.url ?? "").split("?")[0]).replace(/^\/shop\//, "");
        if (!req.url?.startsWith("/shop/") || !files.has(path)) return next();
        res.setHeader("Content-Type", path.endsWith(".json") ? "application/json" : "model/gltf-binary");
        res.end(readFileSync(files.get(path)));
      });
    },
    generateBundle() {
      for (const [name, file] of shopFiles()) this.emitFile({ type: "asset", fileName: `shop/${name}`, source: readFileSync(file) });
    },
  }],
});
