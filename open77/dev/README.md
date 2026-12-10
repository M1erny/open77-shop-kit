# A local test server on Linux

The game (Steam with Proton), an OPEN//77 server and your shop, all on one Linux machine. You need
no sudo, no Docker and no public host. Each part runs in its own tmux session, and a script checks it.

```sh
dev/local_stack.sh install-db                  # MariaDB 11.4 from the official tarball, utf8mb4, a generated password
dev/local_stack.sh install-server <package>    # the Linux x64 server package (open2077.net/host; a license key)
dev/local_stack.sh up                          # database + server (tmux: shopkit-db, shopkit-server)
```

The first `up` runs the server's **Warden** setup on a loopback URL, which is printed in
`~/op77-local/server.log`. Open it in a browser and give the server a name, the endpoint
`127.0.0.1:11778`, downloads at `http://127.0.0.1:11779/`, and your license key. Then:

```sh
cp dev/store.env.example ~/op77-local/store.env    # or the four numbers /shop.place prints in game
dev/local_stack.sh sync          # the resource, its spot, trace on, the pedestrian zone -> server.jsonc
dev/local_stack.sh down && dev/local_stack.sh up   # convars and resources.load are read at start
dev/local_stack.sh build-world   # the 3D shop at the same spot; then down, up, and a fresh game start
```

In the OPEN//77 launcher, use Direct Connect to `127.0.0.1:11778`.

| Command | |
|---|---|
| `status` | Each part, and `shop.status` from the server console. |
| `sync` | Copies `resources/shop` to the server (it keeps the server-written `data/`), checks that `shared/content.lua` is fresh, and writes into `server.jsonc`: `resources.load`, the convars `shop_origin`, `shop_yaw` and `shop_provider`, `open77_pedestrians_exclusions`, and `shop.trace on` at start. With `PROVIDER=eddies` it also adds `open77_transactions` and the mint rules. If the server runs, it reloads the resource; players reconnect to get new client files. |
| `build-world` | `world/build_world.sh` with `store.env`, installed into the server. |
| `db-utf8` | Converts a latin1 database to utf8mb4 in place (the server must be down; a dump is kept). |
| `logs` | Where the server's, the game's and the in-game browser's logs are. |

Settings come from the environment or from `~/op77-local/stack.env`
([stack.env.example](stack.env.example)). `OP77_DIR` moves everything: `OP77_DIR=~/elsewhere dev/local_stack.sh up`.
Use `DB_PORT` when a MariaDB already runs on 3306, and `STACK` to rename the tmux sessions.
`MARIADB_HOME=<an extracted tarball>` skips the download.

The secrets are the database connection string in `~/op77-local/op77.env` (mode 600) and a webhook
token as `OP77_CONFIG__CONVARS__SHOP_WEBHOOK_TOKEN` in that same file. Nothing secret is written into
this repository or into `server.jsonc`.

What goes wrong, and what to do about it: [TROUBLESHOOTING.md](TROUBLESHOOTING.md).
