-- shopkit_orders settings. Secrets never go here: an API key is a server convar
-- (`set shopkit_orders_api_key "..."` in the server's config, outside git).
ShopKitOrders = {
    -- "mock": the pretend store (nothing leaves the server). "http": the template in http_provider.lua.
    provider = "mock",

    -- 18+ products: "confirm" (the player confirms in the game; the store checks at delivery) or "deny".
    ageMode = "confirm",

    -- Calls a minute per player.
    perMinute = 30,

    -- Which resources may call the exports (your shop resource's name).
    allowedCallers = { "corner24" },

    -- provider = "http": your store's API (https only). The key comes from a convar.
    http = {
        id = "my-store",
        name = "My Store",
        baseUrl = "https://api.my-store.example/v1",
        apiKeyConvar = "shopkit_orders_api_key",
        timeoutMs = 8000,
    },

    -- provider = "mock": what the pretend store sells (the Corner 24 demo's providerSku values).
    mockOffers = {
        { sku = "MOCK-1001", name = "Still Water 0.5 l", price = { amount = 3, currency = "EUR" }, ageRestricted = false, available = true },
        { sku = "MOCK-1002", name = "Cola Soda, can", price = { amount = 4, currency = "EUR" }, ageRestricted = false, available = true },
        { sku = "MOCK-1003", name = "Lemon Soda, can", price = { amount = 4, currency = "EUR" }, ageRestricted = false, available = true },
        { sku = "MOCK-1004", name = "Energy Drink, can", price = { amount = 6, currency = "EUR" }, ageRestricted = false, available = true },
        { sku = "MOCK-1005", name = "Iced Coffee", price = { amount = 7, currency = "EUR" }, ageRestricted = false, available = true },
        { sku = "MOCK-1006", name = "Orange Juice 1 l", price = { amount = 8, currency = "EUR" }, ageRestricted = false, available = true },
        { sku = "MOCK-1007", name = "Salted Crisps", price = { amount = 5, currency = "EUR" }, ageRestricted = false, available = true },
        { sku = "MOCK-1008", name = "Pretzel Sticks", price = { amount = 4, currency = "EUR" }, ageRestricted = false, available = true },
        { sku = "MOCK-1009", name = "Milk Chocolate Bar", price = { amount = 3, currency = "EUR" }, ageRestricted = false, available = true },
        { sku = "MOCK-1010", name = "Instant Noodles Cup", price = { amount = 5, currency = "EUR" }, ageRestricted = false, available = true },
        { sku = "MOCK-1011", name = "Ham Sandwich", price = { amount = 9, currency = "EUR" }, ageRestricted = false, available = true },
        { sku = "MOCK-1012", name = "Rice Ball", price = { amount = 6, currency = "EUR" }, ageRestricted = false, available = true },
        { sku = "MOCK-1013", name = "AA Batteries, 4 pack", price = { amount = 12, currency = "EUR" }, ageRestricted = false, available = true },
        { sku = "MOCK-1014", name = "Pocket Tissues", price = { amount = 2, currency = "EUR" }, ageRestricted = false, available = true },
        { sku = "MOCK-1015", name = "Synth Beer, can", price = { amount = 6, currency = "EUR" }, ageRestricted = true, available = true },
        { sku = "MOCK-1016", name = "Red Wine 0.75 l", price = { amount = 20, currency = "EUR" }, ageRestricted = true, available = true },
    },
}
