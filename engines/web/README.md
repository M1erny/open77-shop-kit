# Your shop in a browser

A minimal three.js viewer: it reads the model manifest and the pick map and shows every pack on its shelf.
Each model is loaded once and drawn as one instanced mesh for all its packs; a missing model is a box of its
size and colour. Click a pack to see what it is. Use it to check a shop's shelves before any game engine, or as
the start of a web shop.

## Run the demo (5 minutes)

```sh
python3 core/tools/make-stand-ins.py core/examples/corner24/stand-ins.json core/.build/stand-ins
cd engines/web
npm install
npm run dev          # open the address it prints
```

## Your own shop

```sh
SHOP_MANIFEST=../../models/my-set/manifest.json SHOP_PICKMAP=../my-shop/pickmap.json npm run dev
SHOP_MANIFEST=... SHOP_PICKMAP=... npm run build      # dist/ is a static site: the viewer and your files in dist/shop/
```

A built viewer also takes `?manifest=<url>&pickmap=<url>`, so one build can show any shop that serves its files.

| File | What |
|---|---|
| `src/shop.js` | Store-local metres to three.js (`(x, y, z) -> (x, z, -y)`, the same yaw), placements, shelf boards. No three.js: tested in Node. |
| `src/main.js` | The page: loading, instancing, the shelves, the camera from the door, clicking. |
| `vite.config.js` | Serves your manifest, pick map and models at `shop/` while you work, and copies them into the build. |

## Checked here

`npm test` (store-local to three.js, yaw, the demo's 431 placements, names) and `npm run build`. The built page was
also opened in headless Chromium: all 431 packs drawn as models, and a click names the pack.
