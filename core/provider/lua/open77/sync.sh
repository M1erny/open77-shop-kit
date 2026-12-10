#!/bin/sh
# Copy the kit's provider files into the shopkit_orders resource (the OPEN//77 server sandbox has no require,
# so the resource carries its own copies). Run after changing core/provider/lua/*.lua; the test checks they match.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
for f in provider.lua mock_provider.lua http_provider.lua; do
  cp "$HERE/../$f" "$HERE/shopkit_orders/server/$f"
done
echo "shopkit_orders/server: provider files copied"
