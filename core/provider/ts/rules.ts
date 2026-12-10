/**
 * The rules every shop applies in front of any provider, so a provider can stay a thin client of a store's API.
 * Wrap once: const provider = withRules(new MyStoreProvider(...), { ageMode: "confirm" }).
 *
 *  1. Consent. Calls that use the player's real store account (link, basket, checkout, order status) need
 *     player.consent === true. Search and product use no account and go through.
 *  2. 18+. Adding an age-restricted product: ageMode "deny" refuses it; "confirm" needs player.adultConfirmed.
 *     The game never claims to verify an age: the store checks it at delivery or collection.
 *  3. No payment in the game. A checkout link must be https; anything else is "unavailable".
 *  4. Arguments are checked before the store sees them (sku, quantity 1..99, query 1..100 characters, limit 1..50).
 *  5. One player cannot flood the store: at most `perMinute` calls a minute each (default 30).
 *  6. Writes are never retried here. A provider that cannot tell whether a write arrived answers "uncertain";
 *     the game then shows the basket again instead of adding twice.
 *  7. A provider that throws becomes "unavailable" (its message goes to `log`, never to the player).
 */
import { fail, type OrderProvider, type Player, type Result } from "./provider.ts";

export type AgeMode = "deny" | "confirm";

export interface RuleOptions {
  ageMode?: AgeMode;
  perMinute?: number;
  now?: () => number;
  log?: (message: string) => void;
}

const SKU = /^[A-Za-z0-9][A-Za-z0-9_.:\-\/]{0,127}$/;

export function checkArgs(call: string, args: unknown[]): string | null {
  const [sku, quantity] = [args[0], args[1]];
  switch (call) {
    case "search": {
      const [query, limit] = args;
      if (typeof query !== "string" || query.trim().length < 1 || query.length > 100) return "query must be 1..100 characters";
      if (limit !== undefined && (!Number.isInteger(limit) || (limit as number) < 1 || (limit as number) > 50)) return "limit must be 1..50";
      return null;
    }
    case "product":
      return typeof sku === "string" && SKU.test(sku) ? null : "bad sku";
    case "basketAdd":
      if (typeof sku !== "string" || !SKU.test(sku)) return "bad sku";
      return Number.isInteger(quantity) && (quantity as number) >= 1 && (quantity as number) <= 99 ? null : "quantity must be 1..99";
    case "basketRemove":
      if (typeof sku !== "string" || !SKU.test(sku)) return "bad sku";
      return quantity === undefined || (Number.isInteger(quantity) && (quantity as number) >= 1 && (quantity as number) <= 99) ? null : "quantity must be 1..99";
    case "orderStatus":
      return typeof sku === "string" && sku.length >= 1 && sku.length <= 128 ? null : "bad order id";
    default:
      return null;
  }
}

const NEEDS_CONSENT = new Set(["link", "linked", "basket", "basketAdd", "basketRemove", "checkoutLink", "orderStatus"]);

export function withRules(inner: OrderProvider, options: RuleOptions = {}): OrderProvider {
  const ageMode = options.ageMode ?? "confirm";
  const perMinute = options.perMinute ?? 30;
  const now = options.now ?? Date.now;
  const log = options.log ?? (() => {});
  const calls = new Map<string, number[]>();

  function limited(player: Player): number {
    const t = now();
    const recent = (calls.get(player.id) ?? []).filter((at) => t - at < 60_000);
    if (recent.length >= perMinute) {
      calls.set(player.id, recent);
      return 60_000 - (t - recent[0]);
    }
    recent.push(t);
    calls.set(player.id, recent);
    return 0;
  }

  async function guard<T>(call: string, player: Player, args: unknown[], run: () => Promise<Result<T>>): Promise<Result<T>> {
    if (!player || typeof player.id !== "string" || !player.id) return fail("invalid_argument", { detail: "no player" });
    const bad = checkArgs(call, args);
    if (bad) return fail("invalid_argument", { detail: bad });
    if (NEEDS_CONSENT.has(call) && player.consent !== true) return fail("consent_required");
    const wait = limited(player);
    if (wait > 0) return fail("rate_limited", { retryAfterMs: wait });
    try {
      const result = await run();
      if (!result || typeof result.ok !== "boolean") return fail("unavailable", { detail: "provider answered no result" });
      return result;
    } catch (error) {
      log(`[provider ${inner.id}] ${call} threw: ${(error as Error)?.message ?? error}`);
      return fail("unavailable");
    }
  }

  return {
    id: inner.id,
    name: inner.name,
    link: (p) => guard("link", p, [], async () => {
      const r = await inner.link(p);
      return r.ok && !r.value.url.startsWith("https://") ? fail("unavailable", { detail: "link is not https" }) : r;
    }),
    linked: (p) => guard("linked", p, [], () => inner.linked(p)),
    search: (p, q, limit) => guard("search", p, [q, limit], () => inner.search(p, q.trim(), limit)),
    product: (p, sku) => guard("product", p, [sku], () => inner.product(p, sku)),
    basket: (p) => guard("basket", p, [], () => inner.basket(p)),
    basketAdd: (p, sku, quantity) => guard("basketAdd", p, [sku, quantity], async () => {
      const offer = await inner.product(p, sku);
      if (!offer.ok) return offer;
      if (offer.value.ageRestricted) {
        if (ageMode === "deny") return fail("age_restricted");
        if (p.adultConfirmed !== true) return fail("age_confirmation_required");
      }
      if (!offer.value.available) return fail("out_of_stock");
      return inner.basketAdd(p, sku, quantity);
    }),
    basketRemove: (p, sku, quantity) => guard("basketRemove", p, [sku, quantity], () => inner.basketRemove(p, sku, quantity)),
    checkoutLink: (p) => guard("checkoutLink", p, [], async () => {
      const r = await inner.checkoutLink(p);
      return r.ok && !r.value.url.startsWith("https://") ? fail("unavailable", { detail: "checkout link is not https" }) : r;
    }),
    orderStatus: (p, id) => guard("orderStatus", p, [id], () => inner.orderStatus(p, id)),
  };
}
