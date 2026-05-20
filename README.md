# XAUUSD Hourly Engine Auto Bridge V9 Clean

This is the clean continuation build for the existing Netlify/Supabase project.

## What this version does

- Uses the Hourly Engine strategy logic from the uploaded Hourly Engine scanner.
- Scans automatically from Netlify every 5 minutes while dashboard is ON.
- Uses Twelve Data live 1-minute candles and builds synthetic 3-minute candles server-side.
- Creates XAUUSD trade ideas automatically when the Hourly Engine confirms an idea after XX:30.
- Sends approved ideas to the MT5 bridge queue.
- MT5 EA polls every 3 seconds and places market trades automatically using the broker's live Bid/Ask price.
- Dashboard controls:
  - ON/OFF
  - TP RR 0.5R to 1.1R
  - scan start time
  - scan finish time
  - cooldown minutes
  - min confirmation score
  - max ideas per day
  - stop distance used by MT5
- Logs scanner ideas, bridge execution, and WIN/LOSS outcomes.

## Use existing Netlify variables

Keep your existing variables:

- SUPABASE_URL
- SUPABASE_SERVICE_ROLE_KEY
- SUPABASE_ANON_KEY
- TWELVEDATA_API_KEY
- BRIDGE_API_KEY
- APP_TIMEZONE
- DEFAULT_SYMBOL

## Supabase

Run only this file:

`supabase/RUN_THIS_ON_EXISTING_SUPABASE.sql`

Do not run multiple SQL files.

## MT5

Use only this file:

`mt5/SemiAutoBridgeEA.mq5`

It is named SemiAutoBridgeEA deliberately so it can overwrite the EA already installed in MT5. The code inside is AUTO execution.

After copying it into `MQL5/Experts`, compile it in MetaEditor and attach it to XAUUSD.

In MT5, allow WebRequest for:

`https://xauusdsemiautomt5bridge.netlify.app`

## Important

The dashboard ON/OFF switch controls whether live scanner ideas are created and whether MT5 receives new trades.
