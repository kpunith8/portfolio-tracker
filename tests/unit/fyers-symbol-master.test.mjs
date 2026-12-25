import test from "node:test";
import assert from "node:assert/strict";
import { indexSymbolMaster } from "../../src/domain/fyers-symbol-master.ts";

test("matches an exact ISIN and handles quoted company names", () => {
  const csv =
    '1,"Example, Limited",50,1,0.05,INE385F01024,session,date,,BSE:EXAMPLE-B\n2,Other,50,1,0.05,INE000A01001,session,date,,BSE:OTHER-A';

  assert.equal(
    indexSymbolMaster(csv, "BSE").uniqueSymbol("INE385F01024"),
    "BSE:EXAMPLE-B",
  );
  assert.equal(
    indexSymbolMaster(csv, "BSE").uniqueSymbol("INE385F01025"),
    null,
  );
});
test("does not choose between multiple tickers with the same ISIN", () => {
  const csv =
    "1,Example,50,1,0.05,INE385F01024,session,date,,BSE:EXAMPLE-A\n2,Example,50,1,0.05,INE385F01024,session,date,,BSE:EXAMPLE-B";

  assert.equal(
    indexSymbolMaster(csv, "BSE").uniqueSymbol("INE385F01024"),
    null,
  );
});

test("resolves renamed NSE tickers only for a unique same-exchange ISIN", () => {
  const row =
    '1,"Example, ETF",50,1,0.05,INE385F01024,session,date,,NSE:NEW-EQ';
  const other = row.replace("NSE:", "BSE:");

  const master = indexSymbolMaster(row + "\n" + other, "NSE");

  assert.equal(master.resolve("NSE:OLD-EQ", "INE385F01024"), "NSE:NEW-EQ");
  assert.equal(master.resolve("NSE:NEW-EQ", "INE385F01025"), null);
  assert.equal(
    indexSymbolMaster(other, "NSE").uniqueSymbol("INE385F01024"),
    null,
  );
  assert.equal(
    indexSymbolMaster(
      row + "\n" + row.replace("NEW", "OTHER"),
      "NSE",
    ).uniqueSymbol("INE385F01024"),
    null,
  );
  assert.equal(
    indexSymbolMaster(
      row + "\n" + row.replace("01024", "01025"),
      "NSE",
    ).uniqueSymbol("INE385F01024"),
    null,
  );
});
