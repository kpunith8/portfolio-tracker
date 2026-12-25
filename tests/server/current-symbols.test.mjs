import test from "node:test";
import assert from "node:assert/strict";
import { registerHooks } from "node:module";

// Next.js supplies this build-time marker; it has no runtime behavior in this test.
registerHooks({
  resolve(specifier, context, nextResolve) {
    if (specifier === "server-only")
      return { url: "data:text/javascript,", shortCircuit: true };

    return nextResolve(specifier, context);
  },
});

const { currentSymbols, streamingSymbols, symbolMaster, symbolMap } =
  await import("../../src/server/fyers/current-symbols.ts");

test("refresh uses current NSE symbols without modifying instruments or sending holdings to the master", async (t) => {
  const items = [
    { symbol: "NSE:OLD-EQ", isin: "INE385F01024" },
    { symbol: "BSE:OLD-A", isin: null },
    { symbol: "NSE:OTHER-EQ", isin: null },
  ];
  const request = t.mock.method(globalThis, "fetch", async (url, options) => {
    assert.equal(options.cache, "no-store");
    assert.equal(url, "https://public.fyers.in/sym_details/NSE_CM.csv");

    return new Response(
      "1,Example,50,1,0.05,INE385F01024,session,date,,NSE:NEW-EQ",
    );
  });

  assert.deepEqual(await currentSymbols(items), [
    "NSE:NEW-EQ",
    "BSE:OLD-A",
    "NSE:OTHER-EQ",
  ]);
  assert.equal(items[0].symbol, "NSE:OLD-EQ");
  assert.deepEqual(await currentSymbols([items[0]]), ["NSE:NEW-EQ"]);

  const aliases = await streamingSymbols(items);

  assert.equal(aliases.get("NSE:NEW-EQ"), "NSE:OLD-EQ");
  assert.equal(aliases.get("BSE:OLD-A"), "BSE:OLD-A");
  assert.equal(
    await streamingSymbols([items[0], { symbol: "NSE:NEW-EQ", isin: null }]),
    null,
  );

  const quotes = await symbolMap(
    [...items, { symbol: "NSE:NEW-EQ", isin: null }],
    (item) => item.symbol,
  );

  assert.equal(quotes.has("NSE:NEW-EQ"), false);
  assert.equal(quotes.get("NSE:OTHER-EQ"), "NSE:OTHER-EQ");
  assert.equal(request.mock.callCount(), 1);
});

test("large BSE masters bypass the Next data cache and failed downloads can retry", async (t) => {
  const csv =
    "1,Example,50,1,0.05,INE385F01024,session,date,,BSE:NEW-A\n".repeat(41000);
  let count = 0;
  const request = t.mock.method(globalThis, "fetch", async () =>
    ++count === 1 ? new Response(null, { status: 503 }) : new Response(csv),
  );

  assert.equal(await symbolMaster("BSE"), null);
  assert.equal(
    (await symbolMaster("BSE")).uniqueSymbol("INE385F01024"),
    "BSE:NEW-A",
  );
  assert.equal(
    (await symbolMaster("BSE")).uniqueSymbol("INE385F01024"),
    "BSE:NEW-A",
  );
  assert.equal(request.mock.callCount(), 2);
  for (const call of request.mock.calls) {
    assert.equal(
      call.arguments[0],
      "https://public.fyers.in/sym_details/BSE_CM.csv",
    );
    assert.equal(call.arguments[1].cache, "no-store");
  }
});
