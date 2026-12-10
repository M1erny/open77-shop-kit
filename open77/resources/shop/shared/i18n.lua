-- =============================================================================
-- shop -- shared/i18n.lua: every word a player reads, in one place
-- =============================================================================
-- Loaded by the server and by every client. Add a language by copying the "en"
-- block (ShopConfig.language picks it; a missing key falls back to English).
-- Keep to letters every in-game font has: world cards are drawn by the client
-- plugin with its own font (plain Latin letters, digits, € $ · … are safe).
-- =============================================================================

ShopText = {
    en = {
        -- refusals (reason codes the server answers with)
        too_far = "Step closer to the shelf.",
        too_far_till = "Step up to a till.",
        not_in_store = "You are not in the shop.",
        not_placed = "The shop is not open here yet.",
        unknown_product = "That is not for sale here.",
        not_in_basket = "That is not in your basket.",
        basket_full = "Your basket is full.",
        basket_empty = "Your basket is empty.",
        basket_changed = "Your basket changed: look at the till again.",
        quote_expired = "The receipt is old: look at the till again.",
        unknown_order = "That receipt is not known any more: look at the till again.",
        age_denied = "18+ products are not sold to you here.",
        age_restricted = "18+: hold the key at the till to confirm you are 18 or older.",
        dead = "Not now.",
        busy = "One moment, the till is still working.",
        pending = "Your last payment is still being checked. Hold again in a moment.",
        in_doubt = "The payment's outcome is not known yet. Hold again in a moment: nothing is charged twice.",
        provider_unavailable = "The till is offline right now. Nothing was charged.",
        internal_error = "Something went wrong at the till. Nothing was charged.",
        answer_too_large = "The shop's answer was too big for the game (a bug: tell the server owner).",
        rate_limited = "Slow down a little.",
        invalid_request = "That did not work.",

        -- cards, toasts, the basket page
        card_take = "[%s] take",
        card_put_back = "[%s] put back",
        card_in_basket = "%d in basket",
        card_age = "18+",
        card_price = "%s · %d €$",
        till_hold = "Hold [%s] to pay %d €$",
        till_hold_age = "Hold [%s] to pay %d €$ (and confirm you are 18+)",
        till_items = "%d item(s)",
        till_empty = "Your basket is empty: take something from the shelves",
        till_checking = "The till is reading your basket…",
        till_paying = "Paying…",
        till_done = "Done. %s",
        till_failed = "Not paid: %s",
        toast_added = "Added: %s (%d in basket)",
        toast_removed = "Put back: %s",
        toast_paid = "Paid. Thank you!",
        prompt_basket = "Basket",
        prompt_basket_desc = "See what you have, put things back, pay",
        key_take = "Shop: take from the shelf",
        key_put_back = "Shop: put back",
        key_confirm = "Shop: hold to pay at the till",
        unexpected = "That did not work (%s).",
    },
}

function ShopText.get(lang, key)
    local t = ShopText[lang] or ShopText.en
    return t[key] or ShopText.en[key]
end

-- The words for a refusal, or nil when there are none (the caller then shows the code).
function ShopText.reason(lang, reason)
    if type(reason) ~= "string" then return nil end
    local base = reason:match("^([%w_]+)") or reason
    return ShopText.get(lang, base)
end
