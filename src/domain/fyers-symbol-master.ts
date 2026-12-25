/** Build both directions once per public master. Ambiguous keys resolve to null. */
export function indexSymbolMaster(csv: string, exchange: "BSE" | "NSE") {
  const symbols = new Map<string, string | null>();
  const identities = new Map<string, string | null>();

  function add(map: Map<string, string | null>, key: string, value: string) {
    map.set(key, map.has(key) && map.get(key) !== value ? null : value);
  }

  for (const line of csv.split(/\r?\n/)) {
    const fields: string[] = [];
    let field = "",
      quoted = false;

    for (let index = 0; index < line.length; index++) {
      const character = line[index];

      if (character === '"') {
        if (quoted && line[index + 1] === '"') {
          field += '"';
          index++;
        } else quoted = !quoted;
      } else if (character === "," && !quoted) {
        fields.push(field);
        field = "";
      } else field += character;
    }

    if (quoted) continue;
    fields.push(field);

    const isin = fields[5],
      symbol = fields[9];

    if (
      !/^[A-Z]{2}[A-Z0-9]{9}[0-9]$/.test(isin ?? "") ||
      !symbol?.startsWith(exchange + ":") ||
      !/^(?:BSE|NSE):[A-Z0-9&.-]+-[A-Z0-9]+$/.test(symbol)
    )
      continue;

    add(symbols, isin, symbol);
    add(identities, symbol, isin);
  }

  function uniqueSymbol(isin: string) {
    const symbol = symbols.get(isin);

    return symbol && identities.get(symbol) === isin ? symbol : null;
  }

  return {
    uniqueSymbol,
    resolve(symbol: string, isin: string) {
      if (identities.has(symbol))
        return identities.get(symbol) === isin ? symbol : null;

      return symbols.has(isin) ? uniqueSymbol(isin) : symbol;
    },
  };
}
