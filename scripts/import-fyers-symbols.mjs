import { neon } from "@neondatabase/serverless";
import nextEnv from "@next/env";

async function main() {
  if (process.argv.slice(2).some((arg) => arg !== "--dry-run"))
    throw new Error("Unknown option");
  nextEnv.loadEnvConfig(process.cwd());
  if (!process.env.DATABASE_URL) throw new Error("DATABASE_URL is missing.");

  const rows = [];

  for (const exchange of ["NSE", "BSE"]) {
    const response = await fetch(
      `https://public.fyers.in/sym_details/${exchange}_CM_sym_master.json`,
      { signal: AbortSignal.timeout(30_000) },
    );

    if (!response.ok)
      throw new Error(
        `Could not download ${exchange} symbol master (HTTP ${response.status}).`,
      );

    const data = await response.json();
    const entries = Object.entries(data);

    if (entries.length < 1000)
      throw new Error(`${exchange} symbol master is incomplete.`);
    for (const [key, value] of entries) {
      if (
        !key.startsWith(exchange + ":") ||
        value.symTicker !== key ||
        value.exchangeName !== exchange ||
        !value.exSymbol ||
        !value.symDetails
      )
        throw new Error(`Invalid ${exchange} symbol master record: ${key}`);
      rows.push({
        fyers_symbol: key,
        exchange,
        trading_symbol: value.exSymbol,
        name: value.symDetails,
        isin: value.isin || null,
        series: value.exSeries || null,
        trade_status: value.tradeStatus ?? null,
        source_date: /^\d{4}-\d{2}-\d{2}$/.test(value.lastUpdate)
          ? value.lastUpdate
          : null,
      });
    }
  }

  const sql = neon(process.env.DATABASE_URL);

  const preview = process.argv.includes("--dry-run");
  const [result] =
    await sql`SELECT refresh_fyers_catalog(${JSON.stringify(rows)}::jsonb, ${preview}::boolean) AS summary`;

  console.log(
    preview ? "FYERS preview" : "Verified FYERS refresh",
    result.summary,
  );
}

main().catch((error) => {
  console.error(
    "FYERS catalog refresh failed.",
    error.name,
    error.code ?? error.cause?.code ?? "",
  );
  process.exitCode = 1;
});
