-- =============================================================================
-- shopkit_orders -- real orders for a shop on an OPEN//77 server
-- =============================================================================
-- One small server resource that holds the shop's ORDER PROVIDER (a real
-- store's API, or the mock) and offers it to your shop resource as server
-- exports. Your shop builds the player table from its own session and calls:
--
--   local p = Open77.exports.call("shopkit_orders", "search", player, "water", 10)
--   local result = p:await()      -- { ok = true, value = ... } or { ok = false, reason = ... }
--
-- Exports: link, linked, search, product, basket, basketAdd, basketRemove,
-- checkoutLink, orderStatus (core/provider/lua/provider.lua has the shapes).
-- Only resources listed in config.lua (allowedCallers) may call them.
--
-- Install: copy this folder and core/provider/lua/{provider,mock_provider,http_provider}.lua
-- into the folder's server/ (tools in core/docs/WRITE_A_PROVIDER.md), then `ensure shopkit_orders`.
-- =============================================================================
resource "shopkit_orders"
version "0.1.0"
open77_version ">=0.0.1"
auto_start true

-- The mock needs no permission. A real store's web API needs outbound HTTP:
-- uncomment this and add the API's host to server.jsonc "http.allowedHosts".
-- permissions { "http.request" }

-- Load order matters: the server sandbox has no require.
server_script "server/config.lua"
server_script "server/provider.lua"
server_script "server/mock_provider.lua"
server_script "server/http_provider.lua"
server_script "server/main.lua"
