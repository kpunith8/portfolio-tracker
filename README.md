# Portfolio Tracker

A personal investment tracker built with Next.js, Kinde, Neon PostgreSQL and FYERS. It records user-owned stock purchases and FIFO sales, shows holdings and transactions, and displays dated market prices and portfolio history. FYERS supplies market data; it does not synchronize broker holdings or place orders.

## Setup

Use a Node.js version supported by the installed Next.js release. Create a private `.env.local` with the variables below, configure the corresponding provider applications, then run `npm ci` and `npm run dev`. Open [localhost:3000](http://localhost:3000). Never commit credentials or tokens.

### Kinde

Create a Kinde backend web application and set:

- `KINDE_CLIENT_ID`, `KINDE_CLIENT_SECRET`, `KINDE_ISSUER_URL`: application credentials and issuer.
- `KINDE_SITE_URL`, `KINDE_POST_LOGOUT_REDIRECT_URL`: `http://localhost:3000` locally.
- `KINDE_POST_LOGIN_REDIRECT_URL`: `http://localhost:3000/dashboard` locally.

Allow `http://localhost:3000/api/auth/kinde_callback` as a callback and `http://localhost:3000` as a logout URL in Kinde. Configure matching HTTPS URLs for production. See the [Kinde Next.js SDK documentation](https://docs.kinde.com/developer-tools/sdks/backend/nextjs-sdk/).

### Neon

Set `DATABASE_URL` to a private Neon PostgreSQL connection string. Use separate databases or branches for development, preview and production. Run versioned migrations explicitly and in order against the intended database: `npm run db:migrate:001` through `npm run db:migrate:010`. Migration 001 predates the migration ledger and fails if its table already exists; inspect existing schema and back up data before migrating. Never run migrations automatically at startup or build time.

The server uses the Neon serverless driver and application-level user scoping, not database row-level security; restrict database credentials and assess additional isolation before broad multi-user use. The database storage budget is 1 GB, including indexes and user data.

### FYERS

The configured Kinde owner can connect an individual FYERS app with Market Data permission in **Settings**. Set these server-only variables:

- `FYERS_APP_ID` and `FYERS_SECRET_ID`: FYERS application credentials.
- `FYERS_REDIRECT_URI`: the exact registered callback, for example `http://localhost:3000/api/fyers/callback` if accepted by FYERS; use HTTPS in production.
- `FYERS_OWNER_KINDE_ID`: the owner's Kinde user ID; only this user can connect and use FYERS market data.
- `FYERS_SESSION_SECRET`: a unique random secret of at least 32 characters; generate one with `openssl rand -hex 32`.

Restart the server after changing variables, sign in as the owner and select **Connect FYERS**. FYERS and Kinde sessions are separate; FYERS tokens expire daily at 6:30 a.m. and may expire earlier. Reconnect in Settings when required. The encrypted, HTTP-only cookie is bound to the Kinde user; tokens are not stored in the database. Confirm provider entitlements and data-use rights before extending access to other users.

## Usage and limitations

- Record stock purchases and FIFO sales; holdings and transaction lists use stored transactions, with server-side sorting and 20-row pagination. ETFs from the existing import appear under Stocks.
- Purchase deletion is permanent and requires confirmation; it is blocked when a sale exists on or after the purchase date. Oversells and trades dated before a later sale are rejected because sale-allocation replay is not implemented.
- The dashboard plots reconstructed holdings at available daily closes; investment details show dated value history, purchase-level CAGR and investment XIRR when supported. Purchases and sales affect value charts, so they are not return charts; XIRR is unavailable for ambiguous or unsupported cash flows.
- Missing or outdated prices are labeled or shown as unavailable; historical coverage can be incomplete and FYERS corporate-action adjustments may not match recorded quantities or older cached prices.
- Brokerage, taxes, edits, duplicate-submission protection, general CSV import, tax reports, mutual funds and debt workflows remain incomplete. Existing seeded purchases with unknown brokerage or taxes disclose the omission; figures are not filing-ready.
- The owner's **Live Market** view streams up to 100 symbols and falls back to dated quotes; 1D movement uses current holdings and previous close, not cash-flow-adjusted return. Missing required prices or previous closes make affected totals unavailable.

## Freshness and operations

- The dashboard's full ledger is cached per authenticated user for 60 seconds; in-app trades immediately invalidate that user's cache, while out-of-band changes may remain stale until revalidation. Portfolio, transaction and detail pages use direct scoped queries.
- Neon stores one current FYERS quote per ticker and portfolio; stale or missing quotes trigger a background refresh after five minutes, in batches of up to 50. Failure retains the dated quote, and the FYERS-reported date does not guarantee the time of the last exchange trade.
- Ticker details use five baseline periods (7, 30 and 90 days, six months and one year), reusing successful checks from the current India date; up to seven baseline rows are permitted, including legacy periods.
- Dashboard daily closes and completed coverage are stored separately. Background backfill requests bounded ranges under a lease; missing coverage, partial data and unavailable dates can leave gaps. `no_data` is retried after 24 hours; historical closes are not overwritten. An unambiguous exact ISIN match can provide labeled BSE fallback for missing NSE history. Public holidays may be retried because there is no exchange holiday calendar, and older coverage has not been automatically repaired.
- FYERS HTTP requests use `no-store`; a shared database limiter reserves one slot per two seconds, caps the app at 4,000 requests per India day and pauses for at least 60 seconds after a 429. No application-managed portfolio data is persisted in browser storage.
- Live Market uses an on-demand server worker and a transient stream; sharing is process-local, so separate server instances can compete for sockets. In Vercel production, streams rotate after at most 270 seconds and failures retry with backoff; local development and previews do not automatically rotate or retry failures. Vercel system environment variables must be exposed for production detection. Verify production streaming and rotation during market hours after deployment.

See the [technical specification](docs/technical-specification.md) for architecture and data invariants, and [product plan](docs/plan.md) for remaining work.

## Development commands

| Command                                                                                 | Purpose                                                                       |
| --------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------- |
| `npm run dev` / `npm run build` / `npm run start`                                       | Develop, build, or serve the production build                                 |
| `npm run lint` / `npm run format:check` / `npm run typecheck`                           | Check lint, formatting and types                                              |
| `npm test` / `npm run test:unit` / `npm run test:server`                                | Run both suites or either suite individually, with coverage (Node.js 22.15+)  |
| `npm run test:db-schema` / `npm run test:db-ledger` / `npm run test:db-delete-purchase` | Run database tests against an isolated development database                   |
| `npm run test:component` / `npm run test:integration`                                   | Run Playwright React component tests or local fixture-based integration tests |

ESLint enforces blank lines around functions, types, exports and statement groups while keeping related variable declarations together; `npm run lint:fix` applies the spacing rules. Staged source files are linted and formatted by Git hooks; GitHub Actions checks lint, formatting, types and build. Keep documentation and task status current when behavior or setup changes.

The Node.js test runner prints line, branch and function coverage for loaded files under `src/` after each unit or server test run. Untested files that are never loaded, UI/browser coverage, and database integration scripts are not included, so the total is not whole-application coverage.

Keep `@playwright/test` and `@playwright/experimental-ct-react` on the same version: mismatched versions can load multiple Playwright test runners and prevent integration tests from starting. ESLint 9 and TypeScript 6 remain in use because the Next.js ESLint plugins do not yet support ESLint 10 or TypeScript 7. Recheck those constraints when updating dependencies.
The November 2026 npm audit reports a high-severity `picomatch` advisory through development tooling; `npm audit --omit=dev` reports no production advisories. Recheck the audit as upstream fixes become available.

Install Playwright Chromium once with `npx playwright install chromium`. During development and before committing, run the relevant browser spec only, for example `npm run test:component -- tests/components/table.spec.tsx` or `npm run test:integration -- tests/integration/dashboard.spec.ts`; use `--grep` to select an individual test. Run `npm test` for the unit and server suites. GitHub Actions runs all three suites on pull requests and pushes.

The integration suite starts a separate local Next.js fixture application on port 3100, renders the real landing and dashboard routes with sample holdings, history, tax lots and dividend records, and replaces authentication, portfolio data, provider and trade actions with local stubs. The dividend PDF fixture exercises the real preview parser and duplicate classification against stubbed existing records. It does not use Kinde, a database or FYERS, and it must not reuse a running app server. These tests verify UI integration and mock action wiring, not real authentication, SQL, persistence, provider behavior or production deployment; use separate isolated integration/provider checks for those boundaries. The rollback-only `tests/db/dividends.sql` checks import ownership, retry keys and conflicts against an isolated PostgreSQL database with migrations applied; do not run it against production.

### FYERS symbol catalog

FYERS publishes [symbol master documentation](https://fyers.in/api-docs/v3/api/market-information/symbol-master/symbol-master-json/) and the two cash-market files used by the importer, [NSE JSON](https://public.fyers.in/sym_details/NSE_CM_sym_master.json) and [BSE JSON](https://public.fyers.in/sym_details/BSE_CM_sym_master.json). For browsing, FYERS also publishes [NSE CSV](https://public.fyers.in/sym_details/NSE_CM.csv) and [BSE CSV](https://public.fyers.in/sym_details/BSE_CM.csv). These lists include funds and other listed instruments. No broker credentials are needed to download them.

Use the intended database with migrations 001–015 already applied. Run `npm run db:migrate:016` once as the database owner. Refresh manually from the project root whenever a listing changes. The commands use the configured database and download fresh masters on each run.

```sh
npm run db:import-fyers-symbols -- --dry-run
npm run db:import-fyers-symbols
npm run db:import-fyers-symbols -- --dry-run
```

Review the preview before applying. Verify the final preview reports zero additions and renames for unchanged files. Investigate conflicts and unmatched instruments separately. Never infer a new ISIN from the ticker or company name. A missing or conflicting listing stays in the catalog with `is_current=false`. Migration 016 restricts new purchases to current symbols. The importer rejects files with fewer than 1,000 entries, drops exceeding 10% of current listings on either exchange, and snapshots whose latest source date has regressed. It uses a single database transaction, logs verified moves in `fyers_symbol_changes` and updates only uniquely matched stock ticker fields and matching NSE dividend labels. Historical provider symbols, stock IDs, trades, FIFO allocations, prices and saved import payloads retain their original values. Missing source dates remain null. No schedule is installed.

Run `tests/db/fyers_catalog_refresh.sql` only on an isolated empty PostgreSQL database after migration 016. The fixture rolls back.

Purchase CSV import accepts up to 1,000 rows in the downloaded template. Use broker ticker symbols and NSE/BSE exchange codes, review any unresolved or ambiguous series, and correct or remove invalid rows before saving. A batch is atomic; retry an uncertain save without editing its rows. Duplicate rows within a file are flagged, but existing ledger duplicates are not checked. The catalog may be stale and may not contain recently listed or historical symbols.

### Mutual funds and debt

Run `npm run db:migrate:013` and `npm run db:migrate:014` against the intended database before using the mutual fund and debt tabs. Record fund names, fractional units, purchase NAVs and optional expense ratios manually, or use the mutual fund CSV template in the purchase dialog. Fund names identify holdings within your portfolio; use the same name for subsequent purchases. Enter dated NAVs from the fund's published information in the portfolio row. Values and returns are unavailable when the latest recorded NAV predates a purchase. Expense ratios are shown for reference and are not deducted again from NAV-based returns.

Debt entries use the Sukanya Yojane, PPF or FD option and record invested amounts without units. Purchases of the same option appear together in an expandable row. Existing debt investments with other names remain visible. Add each interest credit and its credit date using the pencil on the individual purchase row; older group-level credits remain unallocated. Debt XIRR uses purchases and the recorded balance on the date of the latest recorded entry; it does not estimate interest since that date. Purchases can be deleted only when no linked or unallocated interest credits would be orphaned; the recorded balance is the sum of entered principal and credits, not a live balance or estimated interest. The Transactions page filters stock, mutual fund and debt activity; dashboard totals and charts currently cover stocks only. Manual assets do not yet support sales, withdrawals or corrections; eligible debt purchases can be deleted. CSV purchases are saved atomically with owner-scoped retry protection; after an uncertain save, retry unchanged before editing.

### Dividend statements

After backing up the target database, run `npm run db:migrate:015` following migrations 001–014. In Tax report → Dividends, upload a text-based equity dividend PDF with company, ISIN, ex-date, shares, dividend per share, net amount and a printed total. Review the extracted rows and their new, already imported, or conflicting status before saving; a statement containing only duplicates cannot be saved again. PDF files are limited to 4 MB and 30 pages. The importer checks that rows reconcile to the total and skips matching ISIN/ex-date duplicates; conflicts stop the batch. It looks up unambiguous NSE tickers by ISIN in the FYERS catalog and keeps unmatched companies visible. Each portfolio owns its own entries.

Periods are estimates based on the statement's ex-date, not payment dates. Net statement amounts do not establish gross dividend income or withholding. Reconcile with bank statements, AIS and tax records before filing. The company view includes entries for sold holdings. The selected-year report can be saved through the browser print dialog.
