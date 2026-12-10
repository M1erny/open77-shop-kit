// node --test core/provider/ts/   (Node 22.6+; no packages needed)
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { MockProvider, offersFromCatalogue } from "./mock-provider.ts";
import { withRules } from "./rules.ts";

const catalogue = JSON.parse(readFileSync(new URL("../../examples/corner24/catalogue.json", import.meta.url), "utf8"));

function setup(ageMode: "deny" | "confirm" = "confirm") {
  let t = 1_000_000;
  const mock = new MockProvider(offersFromCatalogue(catalogue));
  mock.now = () => t;
  const shop = withRules(mock, { ageMode, now: () => t, perMinute: 30 });
  return { mock, shop, tick: (ms: number) => (t += ms) };
}

const alex = { id: "acct-1", consent: true };

test("search and product need no linked account", async () => {
  const { shop } = setup();
  const found = await shop.search({ id: "acct-9", consent: false }, "water");
  assert.ok(found.ok && found.value.length === 1);
  const one = await shop.product({ id: "acct-9", consent: false }, "MOCK-1002");
  assert.ok(one.ok && one.value.name.startsWith("Cola"));
});

test("the account needs consent first, then a link", async () => {
  const { mock, shop } = setup();
  assert.deepEqual(await shop.basketAdd({ id: "acct-1", consent: false }, "MOCK-1001", 1), { ok: false, reason: "consent_required" });
  assert.equal((await shop.basketAdd(alex, "MOCK-1001", 1) as any).reason, "not_linked");
  const link = await shop.link(alex);
  assert.ok(link.ok && link.value.url.startsWith("https://example.invalid/"));
  assert.ok(mock.completeLink("acct-1"));
  const basket = await shop.basketAdd(alex, "MOCK-1001", 2);
  assert.ok(basket.ok && basket.value.itemCount === 2 && basket.value.total?.amount === 6);
});

test("18+: confirm mode asks, deny mode refuses", async () => {
  for (const mode of ["confirm", "deny"] as const) {
    const { mock, shop } = setup(mode);
    await shop.link(alex);
    mock.completeLink("acct-1");
    const first = await shop.basketAdd(alex, "MOCK-1015", 1);
    assert.equal((first as any).reason, mode === "deny" ? "age_restricted" : "age_confirmation_required");
    const adult = await shop.basketAdd({ ...alex, adultConfirmed: true }, "MOCK-1015", 1);
    if (mode === "deny") assert.equal((adult as any).reason, "age_restricted");
    else assert.ok(adult.ok && adult.value.ageRestricted);
  }
});

test("bad arguments never reach the store", async () => {
  const { shop } = setup();
  for (const r of [await shop.search(alex, ""), await shop.search(alex, "x".repeat(101)), await shop.basketAdd(alex, "MOCK-1001", 0),
    await shop.basketAdd(alex, "MOCK-1001", 1.5), await shop.basketAdd(alex, "../etc", 1), await shop.search(alex, "water", 500)]) {
    assert.equal((r as any).reason, "invalid_argument");
  }
});

test("checkout link, then the order moves on", async () => {
  const { mock, shop, tick } = setup();
  await shop.link(alex);
  mock.completeLink("acct-1");
  await shop.basketAdd(alex, "MOCK-1007", 1);
  await shop.basketAdd(alex, "MOCK-1009", 3);
  const removed = await shop.basketRemove(alex, "MOCK-1009", 1);
  assert.ok(removed.ok && removed.value.itemCount === 3);
  const checkout = await shop.checkoutLink(alex);
  assert.ok(checkout.ok && checkout.value.url.startsWith("https://") && checkout.value.orderId);
  const id = checkout.ok ? checkout.value.orderId! : "";
  assert.equal(((await shop.orderStatus(alex, id)) as any).value.state, "open");
  mock.pay(id);
  assert.equal(((await shop.orderStatus(alex, id)) as any).value.state, "paid");
  tick(2 * 60_000);
  assert.equal(((await shop.orderStatus(alex, id)) as any).value.state, "on_the_way");
  tick(10 * 60_000);
  assert.equal(((await shop.orderStatus(alex, id)) as any).value.state, "delivered");
  assert.equal(((await shop.orderStatus({ id: "acct-2", consent: true }, id)) as any).reason, "not_found");
});

test("rate limit, failures and a throwing provider", async () => {
  const { mock, shop, tick } = setup();
  for (let i = 0; i < 30; i++) await shop.search(alex, "water");
  const limited = await shop.search(alex, "water");
  assert.equal(limited.ok, false);
  assert.ok(!limited.ok && limited.reason === "rate_limited" && (limited.retryAfterMs ?? 0) > 0);
  tick(61_000);
  mock.failNext("uncertain");
  assert.equal(((await shop.search(alex, "water")) as any).reason, "uncertain");
  const logs: string[] = [];
  const broken = withRules({ ...mock, id: "broken", name: "x", search: async () => { throw new Error("socket hang up"); } } as any, { log: (m) => logs.push(m) });
  assert.equal(((await broken.search(alex, "water")) as any).reason, "unavailable");
  assert.match(logs[0], /socket hang up/);
});

test("a non-https checkout link is refused", async () => {
  const { mock } = setup();
  const shop = withRules({ ...mock, id: "plain", name: "x", checkoutLink: async () => ({ ok: true, value: { url: "http://shop.invalid/pay" } }) } as any);
  assert.equal(((await shop.checkoutLink(alex)) as any).reason, "unavailable");
});
