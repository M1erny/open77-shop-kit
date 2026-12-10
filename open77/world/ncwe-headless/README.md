# ncwe-headless (GPL-3.0)

NCWE's own import, cook and export code without the editor window, so a world can be exported on
Linux. This folder is **GPL-3.0-only** (see `LICENSE`), because it builds against
[NCWE-CE](https://github.com/Open2077/NCWE-CE). It is a separate program: the shop resource never
loads it.

```sh
world/ncwe-headless/build.sh          # clones NCWE-CE (commit fc1c9a5f), applies the Linux Oodle patch, builds
```

You normally run it through `world/build_world.sh` (which sets `DOTNET_ROOT` and every option). The
options are listed at the top of `Program.cs`; a missing one stops it with "missing --game" and the like.
Changes from the original tool: generic names, and `--footprint x0,y0,z0,x1,y1,z1` for
`--list-footprint` and `--clear-footprint` (which need a WolvenKit that reads game 2.5 sectors; see
`world/README.md`).
