# Third-party code, tools and downloads

The kit ships only its own work, with one exception (`open77/world/ncwe-headless/`, below). Everything
else it uses is downloaded by you or by a script, from the original source, under that project's licence.

## Included in this repository

| What | Where | Licence | Notes |
|---|---|---|---|
| `ncwe-headless` (Program.cs, the .csproj, `oodle-kraken-linux.patch`, build.sh) | `open77/world/ncwe-headless/` | **GPL-3.0-only** (full text in that folder's `LICENSE`) | A work based on NCWE-CE. A separate command-line program: never linked into, loaded by or shipped with the `shop` resource. |
| Pillow's built-in font, Aileron | drawn into the labels in `assets/src/labels/` | CC0 | Used through `ImageFont.load_default()`; no font file is included. |

Everything else is the kit's own work: code under **MIT** ([LICENSE](LICENSE)), example models and
pictures under **CC0 1.0** ([assets/LICENSE](assets/LICENSE), [open77/world/example/LICENSE](open77/world/example/LICENSE)).
The example goods contain no real brands, logos, product photos or downloaded pictures: the packs'
labels are drawn from plain words and colours by `models/tools/make_label.py`, and the produce was
modelled and painted in code.

## Downloaded when you build or run something (not included)

| What | Fetched by | Licence | Used for |
|---|---|---|---|
| [NCWE-CE](https://github.com/Open2077/NCWE-CE) (commit `fc1c9a5f`) | `open77/world/ncwe-headless/build.sh` (git clone) | GPL-3.0 | `ncwe-headless` builds against its Core, Formats and Export projects. |
| WolvenKit (`wolvenkit.core` 9.0.1, its `libkraken.so`) | NuGet, during the build above | see the WolvenKit project | Cooks meshes and reads game archives inside the exporter. |
| SixLabors.ImageSharp 3.1.12 (an NCWE-CE dependency) | NuGet | Six Labors Split License | Reads your own textures in the exporter. Has published advisories; only feed it your own files. |
| MariaDB 11.4 | `open77/dev/local_stack.sh install-db` (archive.mariadb.org tarball) | GPL-2.0 | The local test database. |
| OPEN//77 server package | you, from the OPEN//77 host page (needs a licence key) | its own terms | The local test server. |
| [ArchiveXL fork 1.28.0-open77.2](https://github.com/Open2077/archive-xl/releases) | you | MIT upstream; see the release | Loads the shop's world package in the game. |
| [three.js](https://threejs.org), [Vite](https://vite.dev) | `npm install` in `engines/web/` | MIT | The web viewer and its build. |
| Pillow, numpy | `uv run` (each tool lists its own dependencies) | MIT-CMU (HPND), BSD-3-Clause | The model tools. |
| [Luau](https://github.com/luau-lang/luau) CLI | you (optional) | MIT | `engines/roblox/tools/check-luau.mjs`. |
| [Rojo](https://rojo.space) | you (optional) | MPL-2.0 | Syncs `engines/roblox/` into Studio. |
| Unreal Engine 5 | you | Epic's EULA | `engines/unreal/`. Nothing from the engine is in the kit. |
| Blender | you (optional) | GPL-2.0-or-later | Runs `open77/world/example/make_example.py`. The models it writes are yours (CC0 here). |

Cyberpunk 2077 and its game files belong to CD PROJEKT RED. The exporter reads the game's archives on
your machine to cook your models; no game files are in this repository.
