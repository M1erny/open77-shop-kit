#!/usr/bin/env bash
# =============================================================================
# open77/dev/local_stack.sh -- an OPEN//77 test server on one Linux machine, next to the game.
# No sudo, no Docker: MariaDB from the official binary tarball, each part in its own tmux session.
#
#   dev/local_stack.sh install-db                 MariaDB into $OP77_DIR (utf8mb4, a generated password)
#   dev/local_stack.sh install-server <zip|url>   the OPEN//77 Linux server package into $OP77_DIR/server
#   dev/local_stack.sh up | down | status         database + server in tmux ($STACK-db, $STACK-server)
#   dev/local_stack.sh sync                       copy the shop resource(s) to the server, write the
#                                                 store's spot and the test settings into server.jsonc,
#                                                 reload the resource if the server runs
#   dev/local_stack.sh build-world                the 3D shop (world/build_world.sh) into the server
#   dev/local_stack.sh db-utf8                    convert a latin1 database to utf8mb4 (server down)
#   dev/local_stack.sh logs                       where the server's and the game's logs are
#
# Settings: environment, or the file $OP77_DIR/stack.env (dev/stack.env.example lists them all).
# Secrets (the database password) live in $OP77_DIR/op77.env, mode 600, never in this repository.
# =============================================================================
set -euo pipefail
KIT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"           # the open77/ folder
OP77_DIR="${OP77_DIR:-$HOME/op77-local}"
# shellcheck disable=SC1091
[ -f "$OP77_DIR/stack.env" ] && . "$OP77_DIR/stack.env"
STACK="${STACK:-shopkit}"                       # tmux session prefix: <STACK>-db, <STACK>-server
SERVER="${SERVER_DIR:-$OP77_DIR/server}"
LOG="$OP77_DIR/server.log"
STORE_ENV="${STORE_ENV:-$OP77_DIR/store.env}"
DB_PORT="${DB_PORT:-3306}"
DB_NAME="${DB_NAME:-open77}"
DB_USER="${DB_USER:-open77}"
MARIADB_URL="${MARIADB_URL:-https://archive.mariadb.org/mariadb-11.4.9/bintar-linux-systemd-x86_64/mariadb-11.4.9-linux-systemd-x86_64.tar.gz}"
RESOURCES="${RESOURCES:-$KIT/resources/shop}"   # space-separated resource folders to sync
PROVIDER="${PROVIDER:-}"                        # mock | eddies | webhook: written as <res>_provider
GAME_DIR="${GAME_DIR:-$HOME/.local/share/Steam/steamapps/common/Cyberpunk 2077}"

say() { printf '%s\n' "$*"; }
running() { tmux has-session -t "=$1" 2>/dev/null; }      # "=name": exact, not a prefix
stop() { tmux kill-session -t "=$1" 2>/dev/null || true; }
console() { tmux send-keys -t "=$STACK-server:" "$1" Enter; }
MYSQL_BIN="$OP77_DIR/mariadb/bin"
db_ok() { "$MYSQL_BIN/mariadb-admin" --defaults-file="$OP77_DIR/my.cnf" ping >/dev/null 2>&1; }
sql() { "$MYSQL_BIN/mariadb" --defaults-file="$OP77_DIR/my.cnf" -N -B "$@"; }
# "utf8mb4 0" when the database and every text column are utf8mb4-safe
db_charset() {
  sql -e "SELECT CONCAT(DEFAULT_CHARACTER_SET_NAME, ' ', (SELECT COUNT(*) FROM information_schema.COLUMNS
    WHERE TABLE_SCHEMA='$DB_NAME' AND CHARACTER_SET_NAME='latin1')) FROM information_schema.SCHEMATA WHERE SCHEMA_NAME='$DB_NAME'" 2>/dev/null
}
db_charset_ok() { [ "$(db_charset)" = "utf8mb4 0" ]; }
server_ok() { running "$STACK-server" && ss -lun 2>/dev/null | grep -q ":${GAME_PORT:-11778} "; }

start_db() {
  running "$STACK-db" && stop "$STACK-db"
  tmux new-session -d -s "$STACK-db" "$MYSQL_BIN/mariadbd --defaults-file=$OP77_DIR/my.cnf"
  for _ in $(seq 30); do db_ok && return 0; sleep 1; done
  say "database FAILED to start: see $OP77_DIR/mysqld.err"; return 1
}

stop_db() {
  if db_ok; then "$MYSQL_BIN/mariadb-admin" --defaults-file="$OP77_DIR/my.cnf" shutdown && say "$STACK-db down"; fi
  stop "$STACK-db"      # closing the tmux session alone would orphan mariadbd (it ignores the hangup)
}

# ---------------------------------------------------------------------------
# install-db: MariaDB from the tarball, utf8mb4 from the start (the ledger writes names and memos as
# they are: on latin1 one "Ż" fails a whole payment with SQL 1366). MARIADB_HOME=<an extracted
# tarball> skips the download.
# ---------------------------------------------------------------------------
install_db() {
  mkdir -p "$OP77_DIR"; chmod 700 "$OP77_DIR"
  if [ ! -x "$MYSQL_BIN/mariadbd" ]; then
    if [ -n "${MARIADB_HOME:-}" ]; then
      ln -sfn "$MARIADB_HOME" "$OP77_DIR/mariadb"
    else
      mkdir -p "$OP77_DIR/dl"
      local tgz="$OP77_DIR/dl/$(basename "$MARIADB_URL")"
      [ -f "$tgz" ] || curl -fL --progress-bar -o "$tgz" "$MARIADB_URL"
      mkdir -p "$OP77_DIR/mariadb"
      tar -xzf "$tgz" -C "$OP77_DIR/mariadb" --strip-components=1
    fi
  fi
  if [ ! -f "$OP77_DIR/my.cnf" ]; then
    cat > "$OP77_DIR/my.cnf" <<EOF
[mysqld]
character-set-server=utf8mb4
collation-server=utf8mb4_unicode_ci
basedir=$OP77_DIR/mariadb
datadir=$OP77_DIR/data
socket=$OP77_DIR/mysql.sock
pid-file=$OP77_DIR/mysqld.pid
bind-address=127.0.0.1
port=$DB_PORT
default-storage-engine=InnoDB
log-error=$OP77_DIR/mysqld.err
[client]
socket=$OP77_DIR/mysql.sock
port=$DB_PORT
EOF
  fi
  if [ ! -d "$OP77_DIR/data/mysql" ]; then
    "$OP77_DIR/mariadb/scripts/mariadb-install-db" --defaults-file="$OP77_DIR/my.cnf" --auth-root-authentication-method=socket \
      > "$OP77_DIR/install.log" 2>&1 || { say "mariadb-install-db failed: $OP77_DIR/install.log"; exit 1; }
  fi
  db_ok || start_db
  if [ ! -f "$OP77_DIR/op77.env" ]; then
    local pw; pw="$(head -c 24 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 24)"
    sql -e "CREATE DATABASE IF NOT EXISTS \`$DB_NAME\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
      CREATE USER IF NOT EXISTS '$DB_USER'@'127.0.0.1' IDENTIFIED BY '$pw';
      CREATE USER IF NOT EXISTS '$DB_USER'@'localhost' IDENTIFIED BY '$pw';
      GRANT ALL ON \`$DB_NAME\`.* TO '$DB_USER'@'127.0.0.1'; GRANT ALL ON \`$DB_NAME\`.* TO '$DB_USER'@'localhost';"
    umask 077
    printf 'export OP77_DATABASE_CONNECTION="Server=127.0.0.1;Port=%s;Database=%s;User ID=%s;Password=%s"\n' \
      "$DB_PORT" "$DB_NAME" "$DB_USER" "$pw" > "$OP77_DIR/op77.env"
    chmod 600 "$OP77_DIR/op77.env"
    say "database $DB_NAME (utf8mb4) and user $DB_USER created; the connection string is in $OP77_DIR/op77.env (600)"
  fi
  db_charset_ok && say "database ok: $(db_charset | cut -d' ' -f1)" || say "WARNING: database charset $(db_charset): run db-utf8"
}

# ---------------------------------------------------------------------------
# install-server: the package from open2077.net/host (a server license key is needed to run it)
# ---------------------------------------------------------------------------
install_server() {
  local src="${1:-}"
  [ -n "$src" ] || { say "install-server <the Linux x64 server package: a .zip file or its download link>"; exit 2; }
  mkdir -p "$OP77_DIR/dl" "$SERVER"
  local zip="$src"
  if [[ "$src" =~ ^https?:// ]]; then zip="$OP77_DIR/dl/server.zip"; curl -fL --progress-bar -o "$zip" "$src"; fi
  case "$zip" in
    *.zip) unzip -q -o "$zip" -d "$SERVER" ;;
    *.tar.gz|*.tgz) tar -xzf "$zip" -C "$SERVER" ;;
    *) say "unknown package format: $zip"; exit 1 ;;
  esac
  # a package that unpacks into one folder: lift it
  if [ ! -x "$SERVER/start.sh" ] && [ "$(find "$SERVER" -mindepth 1 -maxdepth 1 | wc -l)" = 1 ]; then
    local inner; inner="$(find "$SERVER" -mindepth 1 -maxdepth 1)"; mv "$inner"/* "$SERVER"/ && rmdir "$inner"
  fi
  [ -x "$SERVER/start.sh" ] && say "server package in $SERVER. First start: dev/local_stack.sh up, then open the Warden link in the log" \
    || say "unpacked into $SERVER, but no start.sh there: check the package"
}

# ---------------------------------------------------------------------------
# up / down / status
# ---------------------------------------------------------------------------
up() {
  if db_ok; then say "$STACK-db     already up"; else start_db && say "$STACK-db     up"; fi
  db_charset_ok || { say "$STACK-db     WRONG CHARSET ($(db_charset)): eddies payments would fail with SQL 1366. Run: db-utf8"; exit 1; }
  [ -x "$SERVER/start.sh" ] || { say "no server in $SERVER: dev/local_stack.sh install-server <package>"; exit 1; }
  if server_ok; then say "$STACK-server already up"; return; fi
  running "$STACK-server" && stop "$STACK-server"
  : > "$LOG"
  tmux new-session -d -s "$STACK-server" -c "$SERVER" "bash -c 'source $OP77_DIR/op77.env; ./start.sh 2>&1 | tee $LOG; exec bash'"
  for _ in $(seq 90); do grep -qE 'Registered server|startup failed|Unhandled exception' "$LOG" 2>/dev/null && break; sleep 1; done
  if grep -qE 'startup failed|Unhandled exception' "$LOG"; then say "$STACK-server FAILED: $(grep -m1 -E 'startup failed|Unhandled exception' "$LOG")"; exit 1; fi
  grep -q 'Registered server' "$LOG" && say "$STACK-server up (log: $LOG)" || say "$STACK-server started, not registered yet: tail -f $LOG"
}

down() {
  running "$STACK-server" && stop "$STACK-server" && say "$STACK-server down"
  stop_db
  return 0
}

status() {
  if db_ok; then db_charset_ok && say "$STACK-db     ok" || say "$STACK-db     WRONG CHARSET ($(db_charset))"; else say "$STACK-db     DOWN"; fi
  if server_ok; then
    say "$STACK-server ok"
    for r in $RESOURCES; do console "$(basename "$r").status"; done
    sleep 2
    for r in $RESOURCES; do grep -E "\[resource:$(basename "$r")\] .*status " "$LOG" | tail -4 | sed -E 's/^.*status /  /'; done
  else say "$STACK-server DOWN"; fi
  [ -f "$STORE_ENV" ] && say "store    $(grep -v '^#' "$STORE_ENV" | tr '\n' ' ')" || say "store    no $STORE_ENV yet (stand at the entrance in game: /<res>.place)"
  return 0
}

# ---------------------------------------------------------------------------
# sync: the resource(s) to the server, the spot and the test settings into server.jsonc
# ---------------------------------------------------------------------------
sync() {
  [ -f "$SERVER/server.jsonc" ] || { say "no $SERVER/server.jsonc: install-server first (and start it once for the Warden setup)"; exit 1; }
  local x="" y="" z="" yaw=""
  if [ -f "$STORE_ENV" ]; then
    # shellcheck disable=SC1090
    . "$STORE_ENV"; x="${STORE_X:-}"; y="${STORE_Y:-}"; z="${STORE_Z:-}"; yaw="${STORE_YAW:-}"
  fi
  [ -n "$x" ] || say "note: no store spot in $STORE_ENV: the shop starts unplaced (use /<res>.place in game, then write store.env)"
  local names=()
  mkdir -p "$SERVER/resources/standalone"
  for src in $RESOURCES; do
    local name dst; name="$(basename "$src")"; dst="$SERVER/resources/standalone/$name"; names+=("$name")
    python3 -I "$KIT/tools/gen_content.py" --resource "$src" --check >/dev/null \
      || { say "$name: shared/content.lua is stale: python3 open77/tools/gen_content.py --resource $src"; exit 1; }
    rm -rf "$dst.new"; cp -r "$src" "$dst.new"
    # data/ is written by the server at run time (Open77.kvp: an admin placement): keep it
    [ -d "$dst/data" ] && cp -a "$dst/data" "$dst.new/"
    rm -rf "$dst"; mv "$dst.new" "$dst"
    say "$name synced to $dst"
  done
  python3 -I "$KIT/dev/server_config.py" "$SERVER/server.jsonc" --x "$x" --y "$y" --z "$z" --yaw "$yaw" \
    --provider "$PROVIDER" "${names[@]}"
  if server_ok; then
    console "refresh"; sleep 1
    for n in "${names[@]}"; do console "ensure $n"; sleep 2; console "$n.trace on"; done
    say "reloaded on the running server (players reconnect to get the new client files)"
  fi
}

build_world() {
  [ -f "$STORE_ENV" ] || { say "no $STORE_ENV: STORE_X=... STORE_Y=... STORE_Z=... STORE_YAW=... (from /<res>.place)"; exit 1; }
  STORE_ENV="$STORE_ENV" WORK="$OP77_DIR/build-world" INSTALL_TO="$SERVER/resources/standalone" GAME_DIR="$GAME_DIR" \
    bash "$KIT/world/build_world.sh"
  python3 -I "$KIT/dev/server_config.py" "$SERVER/server.jsonc" --load archivexl --load "${WORLD_NAME:-corner24_world}"
  say "now: dev/local_stack.sh down && dev/local_stack.sh up, then start the game fresh"
}

# The database to utf8mb4, in place (a dump is kept). The game server must be down.
db_utf8() {
  db_ok || { say "the database is not running: dev/local_stack.sh up"; exit 1; }
  running "$STACK-server" && { say "stop the game server first: dev/local_stack.sh down, then start only the database"; exit 1; }
  local dump="$OP77_DIR/$DB_NAME-before-utf8mb4.sql"
  "$MYSQL_BIN/mariadb-dump" --defaults-file="$OP77_DIR/my.cnf" --single-transaction "$DB_NAME" > "$dump"
  say "dump: $dump"
  sql -e "SELECT CONCAT('ALTER TABLE \`', TABLE_NAME, '\` CONVERT TO CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;')
    FROM information_schema.TABLES WHERE TABLE_SCHEMA='$DB_NAME'" > "$OP77_DIR/db-utf8.sql"
  sed -i "1i ALTER DATABASE \`$DB_NAME\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;" "$OP77_DIR/db-utf8.sql"
  if [ -n "${DRY:-}" ]; then cat "$OP77_DIR/db-utf8.sql"; return; fi
  sql "$DB_NAME" < "$OP77_DIR/db-utf8.sql"
  db_charset_ok && say "database $DB_NAME is utf8mb4 now" || { say "still not utf8mb4: $(db_charset)"; exit 1; }
}

logs() {
  say "server:  $LOG   (tail -f; with <res>.trace on every callback is there with its size)"
  local found=""
  for base in "$GAME_DIR" "$HOME/.steam/steam/steamapps/common/Cyberpunk 2077"; do
    if [ -d "$base/red4ext/logs" ]; then
      found="$(find "$base/red4ext/logs" -name 'open77-*.log' -printf '%T@ %p\n' 2>/dev/null | sort -n | tail -1 | cut -d' ' -f2-)"
      [ -n "$found" ] && break
    fi
  done
  say "game:    ${found:-not found (Cyberpunk 2077/red4ext/logs/open77-*.log)}   (the client's side: prompts, cards, dropped frames)"
  say "browser: Cyberpunk 2077/red4ext/plugins/Open77/cache/web/instances/<n>/ (chrome_debug.log, open77-webhost.log)"
}

[ "${BASH_SOURCE[0]}" = "$0" ] || return 0
case "${1:-}" in
  install-db) install_db ;; install-server) install_server "${2:-}" ;;
  up) up ;; down) down ;; status) status ;; sync) sync ;; build-world) build_world ;; db-utf8) db_utf8 ;; logs) logs ;;
  *) awk 'NR > 1 { if (/^# =====/ && ++rule == 2) exit; print }' "$0"; exit 2 ;;
esac
