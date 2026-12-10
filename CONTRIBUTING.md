# Contributing

Thanks for helping. Fixes, new fixture types, new example goods, providers and engine adapters are all
welcome. Issues with a log line or a screenshot from the game help most.

## Before you open a pull request

1. **Run the tests:** `./test.sh` must end with `kit: all checks passed`. Add a test for what you changed:
   the Lua suites in `open77/tests/lua/` run the resource in a fake OPEN//77 runtime, so most server and
   client changes can be tested without the game.
2. **Keep the wire small.** Every answer and push from the `shop` resource must stay under the game
   client's limit (1,024 JSON values, 8 deep). `open77/tests/lua/test_wire_budget.lua` measures them.
3. **Changed `content/*.json`?** Run `python3 open77/tools/gen_content.py` and commit `shared/content.lua` too.
4. **Changed the example goods?** Run `assets/build.sh` and commit the models, previews, manifest and
   contact sheet it writes.
5. **Write docs the way the kit does:** plain English, short sentences, task first ("Do X in 5 minutes"),
   every command copy-pasteable from the kit's top folder.

## What can't go in

This repository is public and free for anyone to reuse, so it must stay clean:

- **No real brands.** No brand or shop names, logos, trade dress, product photos or packshots, and no
  pictures taken from the web. Invent names ("Nova Cola", "Corner 24") and draw labels with
  `models/tools/make_label.py`. A model you add to `assets/` is released under CC0, so it must be
  entirely your own work.
- **No secrets or private data.** No API keys, tokens, passwords, licence keys, `.env` files, private
  hosts or IP addresses (127.0.0.1 in examples is fine), personal paths or emails. Real keys belong in
  environment variables or files the scripts already keep out of git (`store.env`, `stack.env`, `op77.env`).
- **No binaries you can download.** No game files, `.archive` packages, DLLs, Luau or Rojo binaries,
  `node_modules`, or build output. Link to the source and add it to [THIRD_PARTY.md](THIRD_PARTY.md).
- **No files over 10 MB.**
- **Third-party code** only under a licence compatible with MIT (or, inside `open77/world/ncwe-headless/`,
  GPL-3.0), credited in [THIRD_PARTY.md](THIRD_PARTY.md).

By contributing you agree that your code is released under the MIT licence and any example models or
pictures under CC0 1.0.

## Layout rules

- Store-local metres everywhere: +X right seen from the street, +Y into the shop, +Z up, origin on the
  floor in the middle of the door. Each engine converts once, in one place ([engines/README.md](engines/README.md)).
- Models: one `.glb`, metres, base at y = 0, centred, printed front toward +Z ([models/FORMAT.md](models/FORMAT.md)).
- One manifest format for every set of models: [models/FORMAT.md](models/FORMAT.md), checked by
  `core/schemas/model-manifest.schema.json`.
- In the `shop` resource, callbacks, commands and convars follow the folder name, so a renamed copy runs
  next to the original. Keep it that way.
