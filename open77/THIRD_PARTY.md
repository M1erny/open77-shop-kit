# Third-party code and downloads in open77/

| What | Where | Licence | How it is used |
|---|---|---|---|
| NCWE-CE (Night City World Editor, community edition) | not included: `world/ncwe-headless/build.sh` clones https://github.com/Open2077/NCWE-CE at commit `fc1c9a5f` | GPL-3.0 | `ncwe-headless` builds against its Core, Formats and Export projects. |
| `world/ncwe-headless/` (Program.cs, the .csproj, `oodle-kraken-linux.patch`) | included | **GPL-3.0-only** (a work based on NCWE-CE; full text in `world/ncwe-headless/LICENSE`) | A separate command-line program. It is not linked into, loaded by or shipped with the `shop` resource. The rest of `open77/` stays MIT. |
| WolvenKit (`wolvenkit.core` 9.0.1, its `libkraken.so`) | not included: NuGet restores it when `build.sh` runs | see the WolvenKit project | Cooks meshes and decompresses archives inside the exporter. |
| SixLabors.ImageSharp 3.1.12 (an NCWE-CE dependency) | not included: NuGet | Six Labors Split License | Has published advisories; the exporter only reads your own models and textures. |
| MariaDB 11.4 | not included: `dev/local_stack.sh install-db` downloads the official tarball from archive.mariadb.org | GPL-2.0 | The local test database. |
| OPEN//77 server package | not included: from open2077.net/host (a license key is needed) | its own terms | The local test server. |
| ArchiveXL fork v1.28.0-open77.2 | not included: github.com/Open2077/archive-xl releases | its own licence (MIT upstream) | Loads the world package in the game. |

Everything else in `open77/` is the kit's own work: code under the MIT licence (the kit's `LICENSE`),
and the example store in `world/example/` under CC0-1.0 (`world/example/LICENSE`).
