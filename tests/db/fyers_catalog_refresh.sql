-- Run only against an isolated empty database with migrations 001–016.
BEGIN;
INSERT INTO portfolios(kinde_subject) VALUES ('refresh-test');
INSERT INTO fyers_symbol_catalog(fyers_symbol,exchange,trading_symbol,name,isin,series) VALUES
 ('NSE:OLD-EQ','NSE','OLD','Example','INE123A01012','EQ'),
 ('NSE:AMB-EQ','NSE','AMB','Ambiguous','INE123A01013','EQ'),
 ('NSE:REUSED-EQ','NSE','REUSED','Original','INE123A01014','EQ'),
 ('BSE:OLD-A','BSE','OLD','Example','INE123A01012','A');
SELECT import_portfolio_purchases('refresh-test','12345678-1234-1234-1234-123456789000',
 '[{"fyersSymbol":"NSE:OLD-EQ","quantity":"10","price":"101","date":"2024-01-01"}]');
INSERT INTO daily_closing_prices(portfolio_id,instrument_id,market_date,price,provider_symbol)
 SELECT portfolio_id,id,'2024-01-01',105,fyers_symbol FROM instruments WHERE trading_symbol='OLD';
INSERT INTO portfolio_dividends(portfolio_id,isin,company_name,symbol,ex_date,shares,per_share,net_amount,source)
 SELECT id,'INE123A01012','Example','OLD','2024-02-01',10,2,20,'STATEMENT_PDF' FROM portfolios WHERE kinde_subject='refresh-test';

DO $test$
DECLARE
  incoming jsonb := '[
    {"fyers_symbol":"NSE:NEW-EQ","exchange":"NSE","trading_symbol":"NEW","name":"Example","isin":"INE123A01012","series":"EQ"},
    {"fyers_symbol":"NSE:A-EQ","exchange":"NSE","trading_symbol":"A","name":"A","isin":"INE123A01013"},
    {"fyers_symbol":"NSE:B-EQ","exchange":"NSE","trading_symbol":"B","name":"B","isin":"INE123A01013"},
    {"fyers_symbol":"NSE:REUSED-EQ","exchange":"NSE","trading_symbol":"REUSED","name":"New","isin":"INE123A01015"},
    {"fyers_symbol":"BSE:OLD-A","exchange":"BSE","trading_symbol":"OLD","name":"Example","isin":"INE123A01012","series":"A"}]';
  result jsonb;
BEGIN
  BEGIN
    result:=refresh_fyers_catalog(incoming,true);
    IF result->>'renamed'<>'1' OR EXISTS(SELECT FROM instruments WHERE trading_symbol='NEW') THEN RAISE EXCEPTION 'preview failed'; END IF;
    RAISE EXCEPTION 'rollback preview' USING ERRCODE='P0016';
  EXCEPTION WHEN SQLSTATE 'P0016' THEN NULL; END;
  result:=refresh_fyers_catalog(incoming,false);
  IF result->>'instruments_updated'<>'1' OR result->>'dividend_labels_updated'<>'1'
    OR result->>'retained_inactive'<>'2' OR result->>'added'<>'2'
    OR NOT EXISTS (SELECT FROM fyers_symbol_catalog WHERE fyers_symbol='NSE:REUSED-EQ' AND isin='INE123A01014' AND NOT is_current)
    OR NOT EXISTS (SELECT FROM fyers_symbol_changes WHERE previous_symbol='NSE:OLD-EQ' AND current_symbol='NSE:NEW-EQ')
    THEN RAISE EXCEPTION 'unexpected refresh %',result; END IF;
  PERFORM import_portfolio_purchases('refresh-test','12345678-1234-1234-1234-123456789000',
    '[{"fyersSymbol":"NSE:OLD-EQ","quantity":"10","price":"101","date":"2024-01-01"}]');
  BEGIN
    PERFORM import_portfolio_purchases('refresh-test',gen_random_uuid(),
      '[{"fyersSymbol":"NSE:REUSED-EQ","quantity":"1","price":"101","date":"2024-01-01"}]');
    RAISE EXCEPTION 'inactive listing accepted';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT LIKE 'INVALID_SYMBOL:%' THEN RAISE; END IF;
  END;
  IF (SELECT count(*) FROM investment_transactions)<>1 OR NOT EXISTS (
    SELECT FROM instruments i JOIN investment_transactions t ON t.instrument_id=i.id AND t.portfolio_id=i.portfolio_id
    JOIN daily_closing_prices c ON c.instrument_id=i.id AND c.portfolio_id=i.portfolio_id
    WHERE i.fyers_symbol='NSE:NEW-EQ' AND i.trading_symbol='NEW' AND c.provider_symbol='NSE:OLD-EQ'
    AND t.quantity=10 AND t.unit_price=101 AND c.price=105)
    THEN RAISE EXCEPTION 'ledger or price changed'; END IF;
END
$test$;
ROLLBACK;
