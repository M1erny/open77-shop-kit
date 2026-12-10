-- =============================================================================
-- shop -- a convenience store for OPEN//77, driven by content/*.json
-- =============================================================================
-- Look at a pack on a shelf: a card answers on it (name, price, 18+). E takes it,
-- R puts it back, F held at a till pays. The till hands the order to an ORDER
-- PROVIDER (server/providers/): mock (default), eddies (open77_transactions) or
-- webhook (your own service). Guide: open77/README.md; reference: README.md here.
--
-- Rename the folder to rename the resource: callbacks, commands, convars and the
-- ledger's accounts all follow GetCurrentResourceName().
-- =============================================================================
resource "shop"
version "1.0.0"
open77_version ">=0.0.1"
auto_start true

-- Client-delivered dependencies only. Never list open77_transactions or other
-- server-only resources here: a manifest that reaches players and names one is
-- refused by the client (missing_dependency). They are reached through exports.
dependency "open77_interactions >=0.1.0"
dependency "open77_notifications"

permissions {
    "network.events",       -- callbacks and server -> client events (both runtimes)
    "http.request",         -- the webhook provider only; remove it if you do not use it
    "players.life.read",    -- Open77.players.get (heading for /<res>.place), isDead
    "ui.vanilla.map",       -- the map blip
    "ui.vanilla.hud",       -- Open77.hud.notify toasts
    "input.actions",        -- key mappings (take, put back, hold to pay) and isCaptured
}

-- Both runtimes: the products, the pick map and the tills (generated from content/*.json by
-- open77/tools/gen_content.py), and the words.
shared_script "shared/content.lua"
shared_script "shared/i18n.lua"

-- Server scripts in load order (the server sandbox has no require: each file
-- publishes into the global Shop table for the files after it).
server_script "server/config.lua"
server_script "server/lib/util.lua"
server_script "server/lib/wire.lua"
server_script "server/lib/geometry.lua"
server_script "server/lib/catalog.lua"
server_script "server/adapters/runtime.lua"
server_script "server/providers/providers.lua"
server_script "server/providers/mock.lua"
server_script "server/providers/eddies.lua"
server_script "server/providers/webhook.lua"
-- your own provider goes here: server_script "server/providers/myshop.lua"
server_script "server/services/world.lua"
server_script "server/services/pedestrians.lua"
server_script "server/services/basket.lua"
server_script "server/services/till.lua"
server_script "server/main.lua"

client_script "client/immersive.lua"
client_script "client/main.lua"

web_files { "webui/**" }
