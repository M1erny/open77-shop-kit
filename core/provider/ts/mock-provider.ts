/**
 * A pretend store, in memory: build and test a shop's ordering flow before you have any real store's API.
 * It behaves like a careful real provider: no basket before the player links, 18+ products marked, a checkout
 * link to a page (on the reserved example.invalid domain, so it never reaches anyone), and an order that moves
 * from "open" to "delivered" as time passes.
 *
 *   const provider = withRules(new MockProvider(offersFromCatalogue(catalogue)));
 *
 * Test hooks: completeLink(playerId) finishes a link as if the player logged in; failNext(reason) makes the next
 * call fail; pay(orderId) marks an order paid.
 */
import { fail, ok, type Basket, type Offer, type OrderProvider, type OrderState, type Player, type Reason, type Result } from "./provider.ts";

/** Offers from a kit catalogue (core/schemas/catalogue.schema.json): products with a providerSku. */
export function offersFromCatalogue(catalogue: any, currency = "EUR"): Offer[] {
  const adult = new Set((catalogue.categories ?? []).filter((c: any) => c.ageRestricted).map((c: any) => c.id));
  const text = (t: any) => (typeof t === "string" ? t : t?.en ?? Object.values(t ?? {})[0] ?? "");
  return (catalogue.products ?? [])
    .filter((p: any) => p.providerSku)
    .map((p: any) => ({
      sku: p.providerSku,
      name: text(p.name),
      // A real store sets its own prices; the mock reuses the in-game number so the flow is easy to follow.
      price: { amount: Number(p.price), currency },
      ageRestricted: p.ageRestricted === true || p.age18 === true || adult.has(p.category),
      available: true,
    }));
}

const STEPS: OrderState[] = ["open", "paid", "preparing", "on_the_way", "delivered"];

export class MockProvider implements OrderProvider {
  readonly id = "mock";
  readonly name = "Mock store (nothing is real)";
  stepMs = 60_000;
  now: () => number = Date.now;
  #offers: Map<string, Offer>;
  #linked = new Set<string>();
  #pendingLinks = new Set<string>();
  #baskets = new Map<string, Map<string, number>>();
  #orders = new Map<string, { player: string; createdAt: number; paidAt?: number; state?: OrderState }>();
  #next: Reason | null = null;
  #count = 0;

  constructor(offers: Offer[]) {
    this.#offers = new Map(offers.map((o) => [o.sku, o]));
  }

  failNext(reason: Reason): void {
    this.#next = reason;
  }

  completeLink(playerId: string): boolean {
    if (!this.#pendingLinks.delete(playerId)) return false;
    this.#linked.add(playerId);
    return true;
  }

  pay(orderId: string): boolean {
    const order = this.#orders.get(orderId);
    if (!order || order.paidAt) return false;
    order.paidAt = this.now();
    return true;
  }

  #failing(): Reason | null {
    const reason = this.#next;
    this.#next = null;
    return reason;
  }

  #view(player: Player): Basket {
    const lines = [...(this.#baskets.get(player.id) ?? new Map()).entries()].map(([sku, quantity]) => {
      const offer = this.#offers.get(sku)!;
      return { sku, name: offer.name, quantity, price: offer.price, ageRestricted: offer.ageRestricted };
    });
    const currency = lines[0]?.price?.currency ?? "EUR";
    const amount = lines.reduce((sum, l) => sum + (l.price?.amount ?? 0) * l.quantity, 0);
    return {
      lines,
      itemCount: lines.reduce((sum, l) => sum + l.quantity, 0),
      total: lines.length ? { amount: Math.round(amount * 100) / 100, currency } : null,
      ageRestricted: lines.some((l) => l.ageRestricted),
    };
  }

  async link(player: Player): Promise<Result<{ url: string }>> {
    const reason = this.#failing();
    if (reason) return fail(reason);
    this.#pendingLinks.add(player.id);
    return ok({ url: `https://example.invalid/link?player=${encodeURIComponent(player.id)}` });
  }

  async linked(player: Player): Promise<Result<{ linked: boolean }>> {
    return ok({ linked: this.#linked.has(player.id) });
  }

  async search(_player: Player, query: string, limit = 10): Promise<Result<Offer[]>> {
    const reason = this.#failing();
    if (reason) return fail(reason);
    const words = query.toLowerCase().split(/\s+/).filter(Boolean);
    const found = [...this.#offers.values()].filter((o) => words.every((w) => o.name.toLowerCase().includes(w)));
    return ok(found.slice(0, limit));
  }

  async product(_player: Player, sku: string): Promise<Result<Offer>> {
    const reason = this.#failing();
    if (reason) return fail(reason);
    const offer = this.#offers.get(sku);
    return offer ? ok(offer) : fail("not_found");
  }

  async basket(player: Player): Promise<Result<Basket>> {
    if (!this.#linked.has(player.id)) return fail("not_linked");
    return ok(this.#view(player));
  }

  async basketAdd(player: Player, sku: string, quantity: number): Promise<Result<Basket>> {
    const reason = this.#failing();
    if (reason) return fail(reason);
    if (!this.#linked.has(player.id)) return fail("not_linked");
    if (!this.#offers.has(sku)) return fail("not_found");
    const basket = this.#baskets.get(player.id) ?? new Map<string, number>();
    basket.set(sku, Math.min(99, (basket.get(sku) ?? 0) + quantity));
    this.#baskets.set(player.id, basket);
    return ok(this.#view(player));
  }

  async basketRemove(player: Player, sku: string, quantity?: number): Promise<Result<Basket>> {
    const reason = this.#failing();
    if (reason) return fail(reason);
    if (!this.#linked.has(player.id)) return fail("not_linked");
    const basket = this.#baskets.get(player.id);
    if (!basket?.has(sku)) return fail("not_found");
    const left = quantity === undefined ? 0 : basket.get(sku)! - quantity;
    if (left > 0) basket.set(sku, left);
    else basket.delete(sku);
    return ok(this.#view(player));
  }

  async checkoutLink(player: Player): Promise<Result<{ url: string; orderId: string; expiresAt: string }>> {
    const reason = this.#failing();
    if (reason) return fail(reason);
    if (!this.#linked.has(player.id)) return fail("not_linked");
    const basket = this.#baskets.get(player.id);
    if (!basket?.size) return fail("invalid_argument", { detail: "the basket is empty" });
    const orderId = `MOCK-ORDER-${++this.#count}`;
    this.#orders.set(orderId, { player: player.id, createdAt: this.now() });
    this.#baskets.delete(player.id);
    return ok({
      url: `https://example.invalid/checkout/${orderId}`,
      orderId,
      expiresAt: new Date(this.now() + 15 * 60_000).toISOString(),
    });
  }

  async orderStatus(player: Player, orderId: string): Promise<Result<{ orderId: string; state: OrderState; updatedAt: string; etaMinutes?: number }>> {
    const order = this.#orders.get(orderId);
    if (!order || order.player !== player.id) return fail("not_found");
    let state: OrderState = "open";
    if (order.paidAt !== undefined) {
      const steps = Math.floor((this.now() - order.paidAt) / this.stepMs);
      state = STEPS[Math.min(STEPS.length - 1, 1 + steps)];
    }
    const left = STEPS.length - 1 - STEPS.indexOf(state);
    return ok({ orderId, state, updatedAt: new Date(this.now()).toISOString(), ...(state !== "delivered" && state !== "open" ? { etaMinutes: Math.round((left * this.stepMs) / 60_000) } : {}) });
  }
}
