import "server-only";
import { indexSymbolMaster } from "../../domain/fyers-symbol-master.ts";

// Share only public reference data. The master can exceed Next's fetch cache limit.
type Exchange = "NSE" | "BSE";

const masters: Partial<
  Record<
    Exchange,
    {
      expires: number;
      index: Promise<ReturnType<typeof indexSymbolMaster> | null>;
    }
  >
> = {};

export function symbolMaster(exchange: Exchange) {
  const master = masters[exchange];

  if (!master || master.expires <= Date.now()) {
    const index = fetch(
      `https://public.fyers.in/sym_details/${exchange}_CM.csv`,
      {
        cache: "no-store",
        signal: AbortSignal.timeout(10000),
      },
    )
      .then((response) => (response.ok ? response.text() : ""))
      .then((csv) => (csv ? indexSymbolMaster(csv, exchange) : null))
      .catch(() => null);

    masters[exchange] = {
      expires: Date.now() + (exchange === "BSE" ? 24 : 1) * 3600000,
      index,
    };
    void index.then((value) => {
      if (!value && masters[exchange]?.index === index)
        delete masters[exchange];
    });

    return index;
  }

  return master.index;
}

type Instrument = { symbol: string; isin: string | null };

export async function currentSymbols(items: Instrument[]) {
  return Promise.all(
    items.map(async ({ symbol, isin }) => {
      if (!isin || !(symbol.startsWith("NSE:") || symbol.startsWith("BSE:")))
        return symbol;

      const master = await symbolMaster(
        symbol.startsWith("NSE:") ? "NSE" : "BSE",
      );

      return master ? master.resolve(symbol, isin) : symbol;
    }),
  );
}

/** Exclude every participant in a collision rather than assigning a tick to the last row. */
export async function symbolMap<T extends Instrument>(
  items: T[],
  key: (item: T) => string,
) {
  const symbols = await currentSymbols(items);
  const result = new Map<string, string>();
  const seen = new Set<string>();

  for (const [index, symbol] of symbols.entries()) {
    if (!symbol) continue;
    if (seen.has(symbol)) result.delete(symbol);
    else result.set(symbol, key(items[index]));
    seen.add(symbol);
  }

  return result;
}

// Subscribe with current tickers and return ticks under the UI's stored keys.
export async function streamingSymbols(items: Instrument[]) {
  const stored = await symbolMap(items, (item) => item.symbol);

  return stored.size === items.length ? stored : null;
}
