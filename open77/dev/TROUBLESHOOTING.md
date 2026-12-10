# Troubleshooting

These are the problems we really hit while building a shop on OPEN//77 (game 2.50, client and server
2.50.0+op77.2xx, Linux with Proton, November and December 2026), with the fix for each. Most of them
did not show in offline tests: they show up where a resource meets the platform.

## Where the logs are

| Log | What it tells |
|---|---|
| server: `~/op77-local/server.log` (`dev/local_stack.sh logs`) | With `shop.trace on`: every callback, its outcome and its size (`trace shop:take player=1 -> ok (412 bytes, 31 values, depth 4)`). |
| game: `Cyberpunk 2077/red4ext/logs/open77-*.log` | The client's side: prompts, key presses, `dropped a malformed callback frame`, WebHost crashes, and the shop's own trace lines. |
| in-game browser: `Cyberpunk 2077/red4ext/plugins/Open77/cache/web/instances/<n>/` | `chrome_debug.log`, `open77-webhost.log`. |
| database: `~/op77-local/mysqld.err` | MariaDB start-up and errors. |

A stuck step is found from **both** ends: the server log says what it answered, and the game log says
whether the answer arrived. The shop's own lines in the game log start with `[shop] trace`.

## In game

**The card never shows, and the game log says "dropped a malformed callback frame".**
The game client drops any callback answer or event with **more than 1,024 JSON values or nested deeper
than 8**, and it tells nobody. The server accepts up to 4,096 values and 48 KiB, so it logs "ok". A
31 KB answer with 1,579 values was dropped every time. Keep answers small: this resource ships the
products to the client in `shared/content.lua` and sends ids and counts only. `shop.wire` lists the
biggest answer of every callback, and `server/lib/wire.lua` replaces an oversized answer with
`answer_too_large` so you see it at once.

**A call from a WebUI page fails with `callback_arguments_not_serializable`.**
Tables decoded from the page's JSON carry the bridge's own markers (metatables, null sentinels).
Copy every page payload into plain tables before `Open77.net.callAwait` (`ShopImm.plain` in
`client/immersive.lua`).

**Nothing sees the camera.** `Open77.camera.view()` returns **one table** `{ position, forward }`,
not two values. `client/main.lua` reads the table and logs once when there is no view.

**E does two things at once: it takes a pack and also fires a prompt.**
A key mapping and an `open77_interactions` prompt both hear the same key, and nothing arbitrates
between them. While a pack card is up, this resource suspends its own prompts
(`setEnabled(false)` only touches the caller's prompts). Other resources' mappings still fire: for
example, a reflex resource may have Overdrive on X. That is why the shop uses E, R and F. A mapping
can `consume` the game's own input, but it cannot silence another resource.

**The in-game browser (CEF WebHost) dies about every 3 minutes under Proton.**
CEF 144 starts its on-device-model helper in an **AppContainer** about 180 s after start. Wine has no
AppContainer functions, so `userenv!DeriveAppContainerSidFromAppContainerName` fails to delay-load and
the WebHost exits with `exitMeaning=crashed:ntstatus=0xC06D007F`. That happened on Proton 11,
Experimental and GE-Proton 11-14 alike. A stub `userenv.dll` that *answers* that call does not help:
the broker then hits a `CHECK` on `kernelbase!AppContainerRegisterSid` and exits with `0x80000003`.
The approach that survives in a repro without the game is a stub that **refuses** the AppContainer
calls (`ERROR_NOT_SUPPORTED`). The helper's launch then fails cleanly and the browser lives on. The
stub is loaded through a per-app `DllOverrides` entry for `Open77.WebHost.exe` in the game prefix.
This has not yet been confirmed in a game session of 4 minutes or more. **Design for it.** This
shop's shelves, cards, till, toasts and keys are all native (world anchors, `Open77.hud.notify`, key
mappings), so they keep working while the browser restarts. The basket page is optional, and the
client closes it when the page reloads.

**The players' games crash on load after you added the world.** ArchiveXL 1.27.1 (open77-resources)
crashes game 2.50. Use the Open2077 fork **v1.28.0-open77.2** in the server's `archivexl` resource,
with `requiredMods.unsecured: true` ([world/README.md](../world/README.md#archivexl)).

**The shop's 3D model does not change after a rebuild.** The game keeps a world archive until it is
started fresh. Lua and WebUI changes only need `sync` and a reconnect. World changes need
`build-world`, a server restart **and** a fresh game start.

**The cards float beside the packs.** The resource and the world were placed with different numbers.
Use the same four (`shop_origin`, `shop_yaw`, and `store.env` for `build_world.sh`).

**People walk through the walls.** There is no navmesh, and the game's pedestrian lanes cross your
shop. Make the exclusion zones reach a few metres past the walls where the lanes come in
([world/README.md](../world/README.md#pedestrians-walk-through-your-walls)).

**Litter, mattresses and steam vents stand in the aisles.** That is the game's own world at your spot.
WolvenKit 9 (NCWE-CE) cannot read game 2.5 sectors to delete them. Choose a clean spot.

## Payments

**Every eddies payment ends "aborted"; the server log shows `SQL 1366` just above.** The database is
latin1 (the MariaDB tarball's default), and something non-ASCII reached the ledger, such as a memo
with "Ż" or a player's name. Run `dev/local_stack.sh db-utf8`. New databases from `install-db` are
utf8mb4. This resource sends the ledger ASCII only, and the offline tests fail on any non-ASCII byte
handed to it.

**`mint_denied`.** The mint rule is missing. Rules are set live, so repeat them after every restart
in `startup.commands`, **after** `ensure open77_transactions`:
`tunable.set open77_transactions mint1 shop sys:shop.store * 5000`.

**Players are refused with `missing_dependency` when they join.** A server-only resource, such as
`open77_transactions`, is listed as a `dependency` in a manifest that ships to clients. Reach it
through `Open77.exports.call` instead.

**The player has no money.** Wallets start empty on a fresh server. Use `shop.eddies <playerId> 100`
with the `mint2` rule from the resource's README.

## A login that ends on 127.0.0.1 (OAuth from inside the game)

A shop that links a player's real store account uses OAuth: the browser goes to the store's login,
and the store sends it back to a redirect URI registered once. In a local test nothing public answers
that URI, and pasting a URL into the game does not work. What worked:

1. The player gives consent in game, for example by holding a key at a terminal. The server creates
   the login and logs **only a landing path on its own HTTP handlers**, such as `/<res>/auth/start?s=<handle>`.
   Never log the provider's authorize URL: the OPEN//77 logger redacts `&state=`-style parameters, so a
   URL copied from the log fails with an unknown state.
2. A small watcher on the test machine (`tail -F` of the server log, matching exactly that path)
   opens the landing page in the desktop browser. The page links on to the store's login.
3. The store redirects to `http://127.0.0.1:<port>/<res>/auth/callback?...`.
   `dev/loopback_redirect.py --prefix /<res>/auth/` answers there with a 302 to the same path on the
   server's HTTP handlers (`httpHandlers.listenUrl`, e.g. `127.0.0.1:11781`), where the resource's
   `Open77.http.listen` route completes the link. The bridge never reads or logs the code.
4. The server pushes "linked" to the client. Do not rely on the client asking once: the push can be
   lost, so poll slowly as well.

The kit's [core](../../core/docs/WRITE_A_PROVIDER.md) order provider has the link and consent rules.

## The server

**The server dies at start with `Unhandled exception ... HttpRequestException`.** It fetches its
identity key from the master server at start-up and fails if the network is not fully up, for
example right after a Wi-Fi switch. Wait until `curl https://master.open2077.net/` answers, then run
`down` and `up`.

**Another computer cannot connect.** `network.publicEndpoint` and
`resources.download.publicBaseUrl` must name an address the other computer can reach, and the
firewall must allow UDP 11778 and TCP 11779 (with ufw: `sudo ufw allow 11778/udp` and
`sudo ufw allow 11779/tcp`). Behind a carrier-grade NAT, nobody outside can reach you without a
tunnel or a server elsewhere.

**The launcher stops at an update prompt.** The client wants a newer build than the server's. Keep
client and server builds in step. A deep link (`open77://connect?server=<id>`) does not get past the
prompt.

**A first connect takes long.** The client downloads every resource and the world package from your
machine (`resources.download`).

## Tests and tools

* The offline tests need **Lua 5.4** (`lua5.4`). The game's runtimes are 5.4, and plain `lua` may be
  5.5, which refuses some of the code.
* The fake runtime in `tests/lua/fake_open77.lua` was first written from assumptions, and that hid
  three live bugs: the camera shape, the redacted log URL and the frame limit. When a shape is
  uncertain, read the platform's docs first:
  `gh api repos/Open2077/open77-app/contents/content/docs/<name>.md --jq .content | base64 -d`.
* The OPEN//77 client has a debug bridge, a Windows named pipe `\\.\pipe\Open77.Debug.<pid>`
  (docs: `agent-testing.md`). Under Proton, a small Windows program run with the game's own Wine, in
  the game's prefix, can reach it from Linux.
* Frame rate: the game log's `module us/frame` lines give each resource's CPU cost per frame. On an
  integrated GPU at native resolution, the GPU is the limit, not the scripts.
