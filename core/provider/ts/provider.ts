/**
 * The ORDER PROVIDER interface: how a shop in a game reaches a real store's API. Engine-neutral TypeScript,
 * the same shape as core/provider/lua/provider.lua (OPEN//77 server Lua) so a provider can be written once
 * per store and called from any engine's server.
 *
 * A provider only does six things: search, product, basket add / remove (and read), checkout link, order status.
 * It never takes payment inside the game: the player finishes on the store's own page or app (checkoutLink).
 *
 * Every call answers a Result: { ok: true, value } or { ok: false, reason }. Nothing throws for an expected
 * refusal; a provider that throws is reported as "unavailable" by withRules().
 *
 * Runs as is on Node 22.6+ (type stripping) and in any TypeScript build.
 */

export type Money = { amount: number; currency: string };

/** A product as the store sells it right now. */
export interface Offer {
  /** The store's own id for the product (the catalogue's providerSku). */
  sku: string;
  name: string;
  /** null when the store shows no price for this player yet (not linked, no address). */
  price: Money | null;
  /** Sold to adults only. The provider must say so whenever the store does. */
  ageRestricted: boolean;
  available: boolean;
  size?: string;
  imageUrl?: string;
}

export interface BasketLine {
  sku: string;
  name: string;
  quantity: number;
  price?: Money | null;
  ageRestricted: boolean;
}

export interface Basket {
  lines: BasketLine[];
  itemCount: number;
  total?: Money | null;
  ageRestricted: boolean;
}

export interface CheckoutLink {
  /** https only: the player opens it on their own phone or browser and pays there. */
  url: string;
  /** Optional ISO time after which the link no longer works. */
  expiresAt?: string;
  /** Optional order id to ask orderStatus about later. */
  orderId?: string;
}

export type OrderState =
  | "open"          // basket handed over, not paid yet
  | "paid"
  | "preparing"
  | "on_the_way"
  | "ready"         // ready to collect
  | "delivered"
  | "cancelled"
  | "failed"
  | "unknown";

export interface OrderStatus {
  orderId: string;
  state: OrderState;
  updatedAt?: string;
  etaMinutes?: number;
}

/** Who is asking. Built by the game server, never by the game client. */
export interface Player {
  /** A durable account key (OPEN//77: the player's account id, Roblox: UserId as text). Never a display name. */
  id: string;
  /** The player agreed in the game to link and use their real store account. Ask before the first linked call. */
  consent: boolean;
  /** The player confirmed in the game that they are an adult (age mode "confirm"). The store still checks at delivery. */
  adultConfirmed?: boolean;
}

export type Reason =
  | "consent_required"          // ask the player first (see rules)
  | "not_linked"                // the player has no linked account at the store: call link()
  | "age_restricted"            // 18+ and the shop sells none (age mode "deny")
  | "age_confirmation_required" // 18+: ask the player to confirm they are an adult, then try again
  | "not_found"
  | "out_of_stock"
  | "invalid_argument"
  | "rate_limited"              // wait retryAfterMs, then the player may try again
  | "uncertain"                 // a write may or may not have reached the store: show the basket, never retry blindly
  | "unavailable";              // the store did not answer, or answered something unusable

export type Result<T> = { ok: true; value: T } | { ok: false; reason: Reason; retryAfterMs?: number; detail?: string };

export const ok = <T>(value: T): Result<T> => ({ ok: true, value });
export const fail = <T = never>(reason: Reason, extra: { retryAfterMs?: number; detail?: string } = {}): Result<T> => ({ ok: false, reason, ...extra });

export interface OrderProvider {
  /** Short id, e.g. "mock" or "my-store". */
  readonly id: string;
  /** Shown to players: "Pay in the My Store app". */
  readonly name: string;

  /** Start linking the player's store account (OAuth or similar). Answers the page the player opens. */
  link(player: Player): Promise<Result<{ url: string }>>;
  /** Is the player linked? */
  linked(player: Player): Promise<Result<{ linked: boolean }>>;

  search(player: Player, query: string, limit?: number): Promise<Result<Offer[]>>;
  product(player: Player, sku: string): Promise<Result<Offer>>;

  basket(player: Player): Promise<Result<Basket>>;
  basketAdd(player: Player, sku: string, quantity: number): Promise<Result<Basket>>;
  /** quantity omitted: the whole line goes. */
  basketRemove(player: Player, sku: string, quantity?: number): Promise<Result<Basket>>;

  /** The page where the player pays for the basket, on their own device. */
  checkoutLink(player: Player): Promise<Result<CheckoutLink>>;
  orderStatus(player: Player, orderId: string): Promise<Result<OrderStatus>>;
}
