DO $migration$
DECLARE
  routine regprocedure;
  definition text;
BEGIN
  PERFORM pg_advisory_xact_lock(591406218);
  IF EXISTS (SELECT 1 FROM schema_migrations WHERE version='016_fyers_catalog_refresh') THEN RETURN; END IF;
  IF NOT EXISTS (SELECT 1 FROM schema_migrations WHERE version='015_dividends') THEN RAISE EXCEPTION 'Migration 015 required'; END IF;

  ALTER TABLE fyers_symbol_catalog ADD COLUMN is_current boolean NOT NULL DEFAULT true;
  CREATE TABLE fyers_symbol_changes (
    changed_at timestamptz NOT NULL DEFAULT now(),
    previous_symbol text NOT NULL,
    current_symbol text NOT NULL,
    isin text NOT NULL,
    source_date date,
    PRIMARY KEY (changed_at, previous_symbol)
  );

  -- Keep the existing owner, FIFO and idempotency logic in 012 and 015.
  -- Filter only their catalog lookups, after the existing retry-key checks.
  FOREACH routine IN ARRAY ARRAY[
    'import_portfolio_purchases(text,uuid,jsonb,text)'::regprocedure,
    'import_portfolio_dividends(text,uuid,jsonb)'::regprocedure
  ] LOOP
    definition := pg_get_functiondef(routine);
    IF position('FROM fyers_symbol_catalog WHERE ' IN definition)=0 THEN
      RAISE EXCEPTION 'Unexpected catalog lookup in %',routine;
    END IF;
    EXECUTE replace(definition,'FROM fyers_symbol_catalog WHERE ','FROM fyers_symbol_catalog WHERE is_current AND ');
  END LOOP;

  -- Maintenance only. Use caller privileges, never elevate the application role.
  EXECUTE $ddl$
  CREATE FUNCTION refresh_fyers_catalog(payload jsonb, preview boolean DEFAULT true)
  RETURNS jsonb LANGUAGE plpgsql AS $body$
  DECLARE
    summary jsonb; instruments_changed integer; dividends_changed integer;
  BEGIN
    PERFORM pg_advisory_xact_lock(591406218);
    CREATE TEMP TABLE fyers_incoming ON COMMIT DROP AS
      SELECT * FROM jsonb_to_recordset(payload) AS x(fyers_symbol text, exchange text,
        trading_symbol text, name text, isin text, series text, trade_status integer, source_date date);
    ALTER TABLE fyers_incoming ADD PRIMARY KEY (fyers_symbol);
    ANALYZE fyers_incoming;

    IF EXISTS (SELECT 1 FROM fyers_incoming WHERE exchange IS NULL OR exchange NOT IN ('NSE','BSE')
      OR split_part(fyers_symbol,':',1)<>exchange OR coalesce(trim(trading_symbol),'')=''
      OR coalesce(trim(name),'')='') THEN RAISE EXCEPTION 'Invalid master'; END IF;
    IF EXISTS (
      SELECT 1 FROM (VALUES ('NSE'),('BSE')) e(exchange)
      WHERE (SELECT count(*) FROM fyers_incoming n WHERE n.exchange=e.exchange) <
        0.9 * (SELECT count(*) FROM fyers_symbol_catalog c WHERE c.exchange=e.exchange AND c.is_current)
      OR NOT EXISTS (SELECT 1 FROM fyers_incoming n WHERE n.exchange=e.exchange)
      OR (SELECT max(source_date) FROM fyers_incoming n WHERE n.exchange=e.exchange) <
        (SELECT max(source_date) FROM fyers_symbol_catalog c WHERE c.exchange=e.exchange AND c.is_current)
    ) THEN RAISE EXCEPTION 'Incomplete or older master'; END IF;

    -- Never reassign a reused ticker to a different security.
    CREATE TEMP TABLE fyers_conflicts ON COMMIT DROP AS
      SELECT n.fyers_symbol FROM fyers_incoming n JOIN fyers_symbol_catalog c USING(fyers_symbol)
      WHERE n.isin IS DISTINCT FROM c.isin OR n.exchange<>c.exchange OR n.source_date<c.source_date;
    CREATE TEMP TABLE fyers_moves ON COMMIT DROP AS
      WITH old_ids AS (
        SELECT exchange,isin,min(fyers_symbol) AS old_key FROM fyers_symbol_catalog
        WHERE is_current AND isin ~ '^[A-Z]{2}[A-Z0-9]{9}[0-9]$'
        GROUP BY exchange,isin HAVING count(*)=1
      ), new_ids AS (
        SELECT exchange,isin,min(fyers_symbol) AS new_key FROM fyers_incoming
        GROUP BY exchange,isin HAVING count(*)=1
      )
      SELECT c.fyers_symbol AS old_key,c.trading_symbol AS old_ticker,n.*
      FROM old_ids o JOIN new_ids k USING(exchange,isin)
      JOIN fyers_symbol_catalog c ON c.fyers_symbol=o.old_key
      JOIN fyers_incoming n ON n.fyers_symbol=k.new_key
      WHERE NOT EXISTS (SELECT 1 FROM fyers_incoming x WHERE x.fyers_symbol=o.old_key)
        AND NOT EXISTS (SELECT 1 FROM fyers_symbol_catalog x WHERE x.fyers_symbol=k.new_key)
        AND (c.source_date IS NULL OR n.source_date>=c.source_date);
    ANALYZE fyers_moves;

    IF preview IS FALSE THEN
      LOCK TABLE instruments IN SHARE ROW EXCLUSIVE MODE;
    END IF;
    CREATE TEMP TABLE fyers_targets ON COMMIT DROP AS
      SELECT i.portfolio_id,i.id,m.* FROM instruments i JOIN fyers_moves m
        ON i.exchange=m.exchange AND i.isin=m.isin AND i.fyers_symbol=m.old_key AND i.trading_symbol=m.old_ticker
      WHERE i.asset_type='STOCK' AND NOT EXISTS (
        SELECT 1 FROM instruments other WHERE other.portfolio_id=i.portfolio_id AND other.id<>i.id
          AND other.exchange=i.exchange AND other.is_active
          AND (other.trading_symbol=m.trading_symbol OR other.fyers_symbol=m.fyers_symbol OR other.isin=i.isin)
      );

    SELECT jsonb_build_object(
      'incoming', (SELECT count(*) FROM fyers_incoming),
      'added', (SELECT count(*) FROM fyers_incoming n LEFT JOIN fyers_symbol_catalog c USING(fyers_symbol)
        WHERE c.fyers_symbol IS NULL) - (SELECT count(*) FROM fyers_moves),
      'renamed', (SELECT count(*) FROM fyers_moves),
      'ticker_changes', (SELECT count(*) FROM fyers_moves WHERE trading_symbol<>old_ticker),
      'conflicts', (SELECT jsonb_agg(fyers_symbol ORDER BY fyers_symbol) FROM fyers_conflicts),
      'matched_instruments', (SELECT count(*) FROM fyers_targets),
      'unmatched_instruments', (SELECT count(*) FROM instruments i JOIN fyers_moves m ON i.fyers_symbol=m.old_key
        WHERE i.asset_type='STOCK' AND NOT EXISTS (SELECT 1 FROM fyers_targets t WHERE t.id=i.id))
    ) INTO summary;
    IF preview IS NOT FALSE THEN RETURN summary; END IF;

    INSERT INTO fyers_symbol_changes(previous_symbol,current_symbol,isin,source_date)
      SELECT old_key,fyers_symbol,isin,source_date FROM fyers_moves;
    UPDATE fyers_symbol_catalog c SET fyers_symbol=m.fyers_symbol,trading_symbol=m.trading_symbol,
      name=m.name,series=m.series,trade_status=m.trade_status,source_date=m.source_date,refreshed_at=now()
      FROM fyers_moves m WHERE c.fyers_symbol=m.old_key;

    INSERT INTO fyers_symbol_catalog AS c(fyers_symbol,exchange,trading_symbol,name,isin,series,trade_status,source_date)
      SELECT n.* FROM fyers_incoming n WHERE NOT EXISTS (
        SELECT 1 FROM fyers_conflicts x WHERE x.fyers_symbol=n.fyers_symbol)
      ON CONFLICT (fyers_symbol) DO UPDATE SET trading_symbol=excluded.trading_symbol,name=excluded.name,
        series=excluded.series,trade_status=excluded.trade_status,source_date=excluded.source_date,
        refreshed_at=now(),is_current=true
      WHERE NOT c.is_current OR (c.trading_symbol,c.name,c.series,c.trade_status,c.source_date)
        IS DISTINCT FROM (excluded.trading_symbol,excluded.name,excluded.series,excluded.trade_status,excluded.source_date);
    UPDATE fyers_symbol_catalog c SET is_current=false WHERE is_current AND (
      NOT EXISTS (SELECT 1 FROM fyers_incoming n WHERE n.fyers_symbol=c.fyers_symbol)
      OR EXISTS (SELECT 1 FROM fyers_conflicts x WHERE x.fyers_symbol=c.fyers_symbol));

    UPDATE instruments i SET fyers_symbol=t.fyers_symbol,trading_symbol=t.trading_symbol,updated_at=now()
      FROM fyers_targets t WHERE i.id=t.id AND i.portfolio_id=t.portfolio_id;
    GET DIAGNOSTICS instruments_changed = ROW_COUNT;
    UPDATE portfolio_dividends d SET symbol=m.trading_symbol FROM fyers_moves m
      WHERE m.exchange='NSE' AND m.isin=d.isin AND d.symbol=m.old_ticker AND m.old_ticker<>m.trading_symbol;
    GET DIAGNOSTICS dividends_changed = ROW_COUNT;

    IF EXISTS (SELECT 1 FROM fyers_incoming n LEFT JOIN fyers_symbol_catalog c USING(fyers_symbol)
      WHERE NOT EXISTS (SELECT 1 FROM fyers_conflicts x WHERE x.fyers_symbol=n.fyers_symbol)
      AND (c.is_current IS NOT TRUE OR (c.exchange,c.trading_symbol,c.name,c.isin,c.series,c.trade_status,c.source_date)
      IS DISTINCT FROM (n.exchange,n.trading_symbol,n.name,n.isin,n.series,n.trade_status,n.source_date)))
      OR instruments_changed<>(SELECT count(*) FROM fyers_targets)
    THEN RAISE EXCEPTION 'Catalog verification failed'; END IF;
    RETURN summary || jsonb_build_object('instruments_updated',instruments_changed,'dividend_labels_updated',dividends_changed,
      'current',(SELECT count(*) FROM fyers_symbol_catalog WHERE is_current),
      'retained_inactive',(SELECT count(*) FROM fyers_symbol_catalog WHERE NOT is_current));
  END
  $body$;
  $ddl$;
  REVOKE EXECUTE ON FUNCTION refresh_fyers_catalog(jsonb,boolean) FROM PUBLIC;
  INSERT INTO schema_migrations(version) VALUES ('016_fyers_catalog_refresh');
END
$migration$;
