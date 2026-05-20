-- XAUUSD Hourly Engine Auto Bridge V9
-- RUN THIS ONE FILE ONLY on your existing BRIDGE Supabase project.
-- It is safe to run more than once. It keeps existing data and fixes old RR constraint problems.

create extension if not exists pgcrypto;

-- SETTINGS
create table if not exists public.hourly_engine_settings (
  id uuid primary key default gen_random_uuid(),
  singleton_key text not null unique default 'default',
  symbol text not null default 'XAU/USD',
  max_trade_ideas integer not null default 10,
  cooling_off_minutes integer not null default 30,
  min_confirmation_score integer not null default 70,
  tp1_rr numeric not null default 1.0,
  tp2_rr numeric not null default 1.1,
  pending_expiry_minutes integer not null default 240,
  performance_min_sample integer not null default 30,
  scanner_enabled boolean not null default false,
  scan_start_time text not null default '08:00',
  scan_end_time text not null default '17:00',
  stop_distance numeric not null default 5,
  mt5_symbol text not null default 'XAUUSD',
  updated_at timestamptz not null default now()
);

alter table public.hourly_engine_settings add column if not exists symbol text default 'XAU/USD';
alter table public.hourly_engine_settings add column if not exists max_trade_ideas integer default 10;
alter table public.hourly_engine_settings add column if not exists cooling_off_minutes integer default 30;
alter table public.hourly_engine_settings add column if not exists min_confirmation_score integer default 70;
alter table public.hourly_engine_settings add column if not exists tp1_rr numeric default 1.0;
alter table public.hourly_engine_settings add column if not exists tp2_rr numeric default 1.1;
alter table public.hourly_engine_settings add column if not exists pending_expiry_minutes integer default 240;
alter table public.hourly_engine_settings add column if not exists performance_min_sample integer default 30;
alter table public.hourly_engine_settings add column if not exists scanner_enabled boolean default false;
alter table public.hourly_engine_settings add column if not exists scan_start_time text default '08:00';
alter table public.hourly_engine_settings add column if not exists scan_end_time text default '17:00';
alter table public.hourly_engine_settings add column if not exists stop_distance numeric default 5;
alter table public.hourly_engine_settings add column if not exists mt5_symbol text default 'XAUUSD';
alter table public.hourly_engine_settings add column if not exists updated_at timestamptz default now();

-- Drop old constraints BEFORE cleaning values.
alter table public.hourly_engine_settings drop constraint if exists hourly_engine_rr_order;
alter table public.hourly_engine_settings drop constraint if exists hourly_engine_rr_order_v8;
alter table public.hourly_engine_settings drop constraint if exists hourly_engine_tp1_v8_range;
alter table public.hourly_engine_settings drop constraint if exists hourly_engine_tp1_v9_range;
alter table public.hourly_engine_settings drop constraint if exists hourly_engine_rr_order_v9;

insert into public.hourly_engine_settings (singleton_key)
values ('default')
on conflict (singleton_key) do nothing;

update public.hourly_engine_settings
set symbol = coalesce(nullif(symbol,''), 'XAU/USD'),
    max_trade_ideas = greatest(0, least(50, coalesce(max_trade_ideas, 10))),
    cooling_off_minutes = greatest(0, least(240, coalesce(cooling_off_minutes, 30))),
    min_confirmation_score = greatest(1, least(100, coalesce(min_confirmation_score, 70))),
    tp1_rr = case when tp1_rr is null or tp1_rr < 0.5 or tp1_rr > 1.1 then 1.0 else round(tp1_rr::numeric, 1) end,
    tp2_rr = 1.1,
    pending_expiry_minutes = greatest(30, least(1440, coalesce(pending_expiry_minutes, 240))),
    performance_min_sample = greatest(10, least(200, coalesce(performance_min_sample, 30))),
    scanner_enabled = coalesce(scanner_enabled, false),
    scan_start_time = coalesce(nullif(scan_start_time,''), '08:00'),
    scan_end_time = coalesce(nullif(scan_end_time,''), '17:00'),
    stop_distance = greatest(0.5, least(50, coalesce(stop_distance, 5))),
    mt5_symbol = coalesce(nullif(mt5_symbol,''), 'XAUUSD'),
    updated_at = now()
where singleton_key = 'default';

-- TP2 exists for compatibility with the Hourly Engine outcome code.
-- Keep it safely above TP1 without blocking the 0.5R-1.1R TP1 selector.
update public.hourly_engine_settings
set tp2_rr = case
  when tp1_rr >= 1.1 then 1.2
  else round((tp1_rr + 0.1)::numeric, 1)
end
where singleton_key = 'default';

alter table public.hourly_engine_settings alter column symbol set not null;
alter table public.hourly_engine_settings alter column max_trade_ideas set not null;
alter table public.hourly_engine_settings alter column cooling_off_minutes set not null;
alter table public.hourly_engine_settings alter column min_confirmation_score set not null;
alter table public.hourly_engine_settings alter column tp1_rr set not null;
alter table public.hourly_engine_settings alter column tp2_rr set not null;
alter table public.hourly_engine_settings alter column pending_expiry_minutes set not null;
alter table public.hourly_engine_settings alter column performance_min_sample set not null;
alter table public.hourly_engine_settings alter column scanner_enabled set not null;
alter table public.hourly_engine_settings alter column scan_start_time set not null;
alter table public.hourly_engine_settings alter column scan_end_time set not null;
alter table public.hourly_engine_settings alter column stop_distance set not null;
alter table public.hourly_engine_settings alter column mt5_symbol set not null;

alter table public.hourly_engine_settings
  add constraint hourly_engine_tp1_v9_range check (tp1_rr >= 0.5 and tp1_rr <= 1.1);
alter table public.hourly_engine_settings
  add constraint hourly_engine_rr_order_v9 check (tp2_rr > tp1_rr);

-- SCANS
create table if not exists public.hourly_engine_scans (
  id uuid primary key default gen_random_uuid(),
  created_at timestamptz not null default now(),
  app_timezone text not null default 'Europe/London',
  local_date text,
  local_time text,
  local_hour integer,
  local_minute integer,
  hour_key text,
  decision_bucket text,
  symbol text not null,
  phase text not null,
  state text not null,
  reversal_score integer not null default 0,
  continuation_score integer not null default 0,
  selected_type text,
  selected_direction text,
  reason text,
  current_price numeric,
  previous_hour_high numeric,
  previous_hour_low numeric,
  current_hour_high numeric,
  current_hour_low numeric,
  raw jsonb not null default '{}'::jsonb
);

alter table public.hourly_engine_scans add column if not exists local_hour integer;
alter table public.hourly_engine_scans add column if not exists local_minute integer;
alter table public.hourly_engine_scans add column if not exists decision_bucket text;

-- IDEAS + WIN/LOSS TRACKING
create table if not exists public.hourly_engine_ideas (
  id uuid primary key default gen_random_uuid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  app_timezone text not null default 'Europe/London',
  local_date text,
  local_time text,
  local_hour integer,
  local_minute integer,
  hour_key text not null,
  time_bucket text,
  decision_minute integer,
  decision_bucket text,
  symbol text not null,
  setup_type text not null,
  direction text not null,
  score integer not null,
  status text not null default 'PENDING',
  entry numeric not null,
  stop_loss numeric not null,
  risk numeric,
  tp1 numeric not null,
  tp2 numeric not null,
  rr_tp1 numeric not null default 1.0,
  rr_tp2 numeric not null default 1.1,
  reason text,
  outcome text,
  outcome_at timestamptz,
  outcome_local_time text,
  triggered_at timestamptz,
  trigger_local_time text,
  entry_hit boolean not null default false,
  tp1_hit boolean not null default false,
  tp2_hit boolean not null default false,
  sl_hit boolean not null default false,
  max_rr_reached numeric not null default 0,
  duration_minutes integer,
  candles_evaluated integer not null default 0,
  evaluation_note text,
  raw jsonb not null default '{}'::jsonb,
  unique (hour_key, symbol, setup_type, direction)
);

alter table public.hourly_engine_ideas add column if not exists local_hour integer;
alter table public.hourly_engine_ideas add column if not exists local_minute integer;
alter table public.hourly_engine_ideas add column if not exists time_bucket text;
alter table public.hourly_engine_ideas add column if not exists decision_minute integer;
alter table public.hourly_engine_ideas add column if not exists decision_bucket text;
alter table public.hourly_engine_ideas add column if not exists risk numeric;
alter table public.hourly_engine_ideas add column if not exists triggered_at timestamptz;
alter table public.hourly_engine_ideas add column if not exists trigger_local_time text;
alter table public.hourly_engine_ideas add column if not exists entry_hit boolean default false;
alter table public.hourly_engine_ideas add column if not exists tp1_hit boolean default false;
alter table public.hourly_engine_ideas add column if not exists tp2_hit boolean default false;
alter table public.hourly_engine_ideas add column if not exists sl_hit boolean default false;
alter table public.hourly_engine_ideas add column if not exists max_rr_reached numeric default 0;
alter table public.hourly_engine_ideas add column if not exists duration_minutes integer;
alter table public.hourly_engine_ideas add column if not exists candles_evaluated integer default 0;
alter table public.hourly_engine_ideas add column if not exists evaluation_note text;
alter table public.hourly_engine_ideas add column if not exists outcome_local_time text;

update public.hourly_engine_ideas
set entry_hit = coalesce(entry_hit, false),
    tp1_hit = coalesce(tp1_hit, false),
    tp2_hit = coalesce(tp2_hit, false),
    sl_hit = coalesce(sl_hit, false),
    max_rr_reached = coalesce(max_rr_reached, 0),
    candles_evaluated = coalesce(candles_evaluated, 0),
    rr_tp1 = case when rr_tp1 is null or rr_tp1 < 0.5 or rr_tp1 > 1.1 then 1.0 else round(rr_tp1::numeric, 1) end,
    rr_tp2 = case when rr_tp2 is null or rr_tp2 <= rr_tp1 then least(1.2, rr_tp1 + 0.1) else rr_tp2 end;

-- BRIDGE QUEUE TO MT5
create table if not exists public.bridge_trade_ideas (
  id uuid primary key default gen_random_uuid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  source text not null default 'HOURLY_ENGINE',
  source_idea_id uuid,
  symbol text not null default 'XAUUSD',
  side text not null,
  rr numeric not null default 1.0,
  stop_distance numeric not null default 5,
  status text not null default 'PENDING',
  seen_at timestamptz,
  accepted_at timestamptz,
  executed_at timestamptz,
  rejected_at timestamptz,
  expired_at timestamptz,
  closed_at timestamptz,
  ticket text,
  position_id text,
  executed_price numeric,
  executed_lot numeric,
  profit numeric,
  error_message text,
  raw jsonb not null default '{}'::jsonb
);

alter table public.bridge_trade_ideas add column if not exists closed_at timestamptz;
alter table public.bridge_trade_ideas add column if not exists position_id text;
alter table public.bridge_trade_ideas add column if not exists profit numeric;
alter table public.bridge_trade_ideas add column if not exists error_message text;
alter table public.bridge_trade_ideas add column if not exists raw jsonb default '{}'::jsonb;

-- EXECUTION LOGS
create table if not exists public.bridge_execution_logs (
  id uuid primary key default gen_random_uuid(),
  created_at timestamptz not null default now(),
  bridge_trade_id uuid,
  action text not null,
  message text,
  raw jsonb not null default '{}'::jsonb
);

-- INDEXES
create index if not exists hourly_engine_scans_created_at_idx on public.hourly_engine_scans (created_at desc);
create index if not exists hourly_engine_scans_hour_key_idx on public.hourly_engine_scans (hour_key);
create index if not exists hourly_engine_ideas_created_at_idx on public.hourly_engine_ideas (created_at desc);
create index if not exists hourly_engine_ideas_status_idx on public.hourly_engine_ideas (status);
create index if not exists hourly_engine_ideas_outcome_idx on public.hourly_engine_ideas (outcome);
create index if not exists hourly_engine_ideas_hour_key_idx on public.hourly_engine_ideas (hour_key);
create index if not exists bridge_trade_ideas_created_at_idx on public.bridge_trade_ideas (created_at desc);
create index if not exists bridge_trade_ideas_status_idx on public.bridge_trade_ideas (status);
create index if not exists bridge_trade_ideas_source_idea_idx on public.bridge_trade_ideas (source_idea_id);
create index if not exists bridge_execution_logs_created_at_idx on public.bridge_execution_logs (created_at desc);

-- DONE
