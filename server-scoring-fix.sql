-- server-side scoring from player picks -- Dec 29, 2026 6:06 AM EST loop run
-- NOT applied. Blocker: Tommy exact override (rides the same approval as
-- admin-practice-not-saved.patch + results-org-binding-fix.sql +
-- results-points-time-fix.sql + live-room-participants set +
-- live-room-host-events set; do not re-ask separately).
-- Run as founder in Supabase pigskin-varsity (oexwdevhpxakuahzadsl) SQL
-- Editor, in the SAME deploy window as server-scoring.patch, with no live
-- room open. Fail-closed: any precheck violation aborts the whole
-- transaction, nothing changes.
--
-- Purpose: correct_count and points stop being client-reported. Clients
-- send their actual picks in a new picks jsonb column; BEFORE INSERT /
-- UPDATE triggers recompute correct_count and points (and, for Defensive,
-- the alignment columns) from picks + the stored answer key +
-- response_time + mode, overriding whatever the client claimed.
--
-- Audit basis (source at QB a0d45bc / OL e3859aa / Defensive c7489d3;
-- live DB not re-read this run):
-- * All three apps insert directly into qb/ol/def_results from
--   saveProfileResult (practice/learn + live call sites), sending
--   correct_count, points, response_time, mode, session_id, question_id,
--   room_code and game_score. game_score is a cumulative integer and
--   write-only (never read); it cannot hold picks, so a new picks jsonb
--   column is added instead of repurposing any existing field.
-- * QB picks are tap coordinates {x,y} in [0,1]: the player gets the
--   same number of clicks as tagged options (Tommy, Dec 29 2026) --
--   1 or 2 taps for conflict reads (1 or 2 tagged defenders), 1 tap for
--   defender reads, one ordered tap per target (max 5) for progression.
--   questionMatch returns correct_count in {0,1,2}: 2 = every defender
--   found, 1 = one of two conflict defenders found (partial credit),
--   0 = none. Conflict keys with more than 2 targets are malformed and
--   rejected (client completeQuestion already refuses them). Answer key:
--   detail.targets, else detail.meta / title QBREAD1 meta targets, else
--   detail defender_1/defender_2 fields written by Coach Setup. Hit
--   radius 0.065. Points 500 per correct: Learn full; timed/live full
--   <=1.5s, linear decay to 0 at 7.5s.
-- * OL picks are tap coordinates (targets mode, 5-7 buttons, bipartite
--   match within 0.065, all-or-nothing) or a choice string (legacy
--   choices mode, not currently playable but code paths remain; timeout
--   sends choice null). Answer key: detail.targets (filtered to valid
--   coords, first 7, mirroring rowToQuestion) or correct_answer column /
--   detail.correctAnswer. Points 1000: Learn full; timed/live full
--   <=1.5s, decay to 0 at 10s.
-- * Defensive picks are placed dots {x,y} in order (max 11, coach count
--   1-11). Answer key: detail.defenderSpots (clamped to [0,1]),
--   detail.spotLabels, detail.defenderCount, detail.tolerance (default
--   0.045). Scoring mirrors scoreAlignmentTags when place_the_secondary
--   spots are all labeled (ordered tags, own position last, position
--   from player_identities for the result's player/org/app='def'), else
--   greedy nearest-unmatched scorePlacedDots. correct_count is the
--   fraction correct/total; points = round(1000 * fraction), NO time
--   decay in any mode including Learn. Alignment columns are recomputed
--   too (added here if missing, same additive columns as
--   supabase/def_results_alignment.sql in the Defensive repo).
-- * Timeout/partial picks are legitimate (timer finish with 0..required-1
--   picks/dots, OL choice null) and save with the recomputed score;
--   more picks than the question allows is rejected.
-- * Null-organization questions are the shared demo bank and stay valid
--   (scored from their key); a question from another organization is
--   rejected here as well as by the pending org-binding trigger, so this
--   set is safe even if applied first. Admin-access practice/learn reps
--   never reach insert once admin-practice-not-saved.patch lands; admin
--   live-room results save and are scored like any player's.
--
-- Backward compatibility (decided, fail-closed): inserts WITHOUT picks
-- are REJECTED, not accepted with client values -- accepting them would
-- leave forgery open to anyone who simply omits picks. Consequence: this
-- SQL and server-scoring.patch (all three apps) must land in one window
-- with no live room. Apply this SQL immediately before pushing the
-- client patches; in the gap, still-old clients get a visible save
-- failure instead of a saved rep. (Pushing clients first inverts the
-- gap: new clients error on the unknown picks column until the SQL
-- lands.) A two-phase accept-null-then-enforce split was rejected: the
-- interim state is exactly today's client-reported forgery.
--
-- What this does NOT close (honest residual): the answer key still ships
-- to the client. Question reads are select('*') for org members, so
-- detail.targets / correctAnswer / defenderSpots / spotLabels are in
-- every player's hands, and live start-snap payloads carry the same key
-- (plus Defensive originalImage). A determined player can submit perfect
-- picks without playing, and response_time is still client-reported (a
-- fast claimed time earns full decay points). This set closes invented
-- correct_count/points, fractional harvesting, and points beyond the
-- formula for the claimed time/picks; it does not close key-copying or
-- time forgery. Phase 2 (separate set, not in this file): player-safe
-- question RPC/view withholding key fields (staff keep full rows for
-- Coach Setup), reveal-answer RPC gated on an existing result row so
-- practice/Learn feedback and live reveal still work after lock,
-- start-snap payloads stripped of key/originalImage, live insert window
-- bound to the host-events start row, and per-snap server start timing
-- if response_time itself must be trusted.
--
-- Deploy order relative to pending sets: live-room-participants SQL
-- first, then live-room-host-events SQL (aborts without participants);
-- results-org-binding and results-points-time SQL any order (server
-- points satisfy the points-time bound and correct domains exactly);
-- this SQL last among SQL, immediately before the client patches
-- (admin + participants + host-events + server-scoring together per
-- repo, pigskindata <founder@pigskindata.com>), live-byte verify, reps.
-- No live room during the window.
--
-- Pre-apply verification queries (read-only; run first, stop and report
-- on surprises instead of forcing):
--   select table_name, column_name, data_type
--     from information_schema.columns
--    where table_schema='public'
--      and table_name in ('qb_results','ol_results','def_results',
--        'qb_questions','ol_questions','def_questions','player_identities')
--    order by 1,2;
--   -- QB questions whose key this trigger cannot resolve (no
--   -- detail.targets/meta and no detail defender fields): playable rows
--   -- here would start failing saves; investigate before applying.
--   select count(*) from public.qb_questions q
--    where coalesce(q.detail->'targets', q.detail->'meta'->'targets') is null
--      and not (q.detail ? 'defender_1_x');
--   -- OL/Defensive key coverage:
--   select count(*) from public.ol_questions q
--    where coalesce(q.detail->>'answerMode','choices')='targets'
--      and coalesce(jsonb_array_length(
--            case when jsonb_typeof(q.detail->'targets')='array'
--                 then q.detail->'targets' else '[]'::jsonb end),0)=0;
--   select count(*) from public.def_questions q
--    where coalesce(jsonb_array_length(
--            case when jsonb_typeof(q.detail->'defenderSpots')='array'
--                 then q.detail->'defenderSpots' else '[]'::jsonb end),0)=0;
--
-- After-apply reps: North ordinary timed + Learn + live reps in all
-- three apps save with points matching the client formula; a forged
-- insert claiming correct_count/points beyond the picks is stored with
-- the recomputed values (or rejected if picks are missing/malformed/
-- oversized); an insert without picks is rejected; a South-question
-- result in North is rejected; Defensive alignment columns match the
-- reveal; admin practice rep leaves counts unchanged (admin patch);
-- South isolation/branding unchanged; host board shows server points.

begin;

-- Prechecks: every column the triggers reference must exist with a
-- usable type, or stop instead of installing triggers that fail at
-- insert time. picks / alignment columns are added below if absent.
do $$
declare
  missing text;
begin
  select string_agg(req.tbl || '.' || req.col, ', ' order by req.tbl, req.col)
    into missing
    from (values
      ('qb_results','organization_id'),('qb_results','player_user_id'),
      ('qb_results','question_id'),('qb_results','mode'),
      ('qb_results','correct_count'),('qb_results','response_time'),
      ('qb_results','points'),
      ('ol_results','organization_id'),('ol_results','player_user_id'),
      ('ol_results','question_id'),('ol_results','mode'),
      ('ol_results','correct_count'),('ol_results','response_time'),
      ('ol_results','points'),
      ('def_results','organization_id'),('def_results','player_user_id'),
      ('def_results','question_id'),('def_results','mode'),
      ('def_results','correct_count'),('def_results','response_time'),
      ('def_results','points'),
      ('qb_questions','id'),('qb_questions','organization_id'),
      ('qb_questions','detail'),('qb_questions','title'),
      ('ol_questions','id'),('ol_questions','organization_id'),
      ('ol_questions','detail'),('ol_questions','category'),
      ('ol_questions','correct_answer'),
      ('def_questions','id'),('def_questions','organization_id'),
      ('def_questions','detail'),('def_questions','category'),
      ('player_identities','user_id'),('player_identities','organization_id'),
      ('player_identities','app'),('player_identities','position')
    ) as req(tbl, col)
   where not exists (
     select 1 from information_schema.columns c
      where c.table_schema = 'public'
        and c.table_name = req.tbl
        and c.column_name = req.col);
  if missing is not null then
    raise exception 'server-scoring precheck missing columns: %', missing;
  end if;

  select string_agg(c.table_name || '.' || c.column_name || ' is ' || c.data_type,
                    ', ' order by c.table_name, c.column_name)
    into missing
    from information_schema.columns c
   where c.table_schema = 'public'
     and ((c.table_name in ('qb_results','ol_results','def_results')
           and c.column_name = 'picks' and c.data_type <> 'jsonb')
       or (c.table_name = 'def_results'
           and c.column_name = 'own_position_correct'
           and c.data_type <> 'boolean')
       or (c.table_name = 'def_results'
           and c.column_name = 'own_position_label'
           and c.data_type <> 'text')
       or (c.table_name = 'def_results'
           and c.column_name in ('teammates_correct','teammates_total')
           and c.data_type not in ('smallint','integer','bigint','numeric')));
  if missing is not null then
    raise exception 'server-scoring precheck column type mismatch: %', missing;
  end if;
end $$;

alter table public.qb_results  add column if not exists picks jsonb;
alter table public.ol_results  add column if not exists picks jsonb;
alter table public.def_results add column if not exists picks jsonb;
-- Defensive alignment columns (additive; same as def_results_alignment.sql)
alter table public.def_results add column if not exists own_position_correct boolean;
alter table public.def_results add column if not exists own_position_label text;
alter table public.def_results add column if not exists teammates_correct integer;
alter table public.def_results add column if not exists teammates_total integer;

-- ---- helpers ------------------------------------------------------------

-- Validate a {v:1, points:[{x,y},...]} picks payload; return coord arrays.
create or replace function public.pigskin_picks_xy(
  p_picks jsonb, p_max integer,
  out xs double precision[], out ys double precision[])
language plpgsql
immutable
set search_path = public
as $$
declare
  elem jsonb;
  keys text[];
begin
  xs := '{}'; ys := '{}';
  if p_picks is null or jsonb_typeof(p_picks) <> 'object' then
    raise exception 'picks required' using errcode = '23514';
  end if;
  if pg_column_size(p_picks) > 4096 then
    raise exception 'picks payload too large' using errcode = '23514';
  end if;
  select array_agg(k order by k) into keys from jsonb_object_keys(p_picks) k;
  if keys is distinct from array['points','v']
     or jsonb_typeof(p_picks->'v') <> 'number'
     or (p_picks->>'v')::numeric <> 1
     or jsonb_typeof(p_picks->'points') <> 'array' then
    raise exception 'malformed picks payload' using errcode = '23514';
  end if;
  if jsonb_array_length(p_picks->'points') > p_max then
    raise exception 'too many picks' using errcode = '23514';
  end if;
  for elem in select value from jsonb_array_elements(p_picks->'points') loop
    if jsonb_typeof(elem) <> 'object' then
      raise exception 'malformed pick' using errcode = '23514';
    end if;
    select array_agg(k order by k) into keys from jsonb_object_keys(elem) k;
    if keys is distinct from array['x','y']
       or jsonb_typeof(elem->'x') <> 'number'
       or jsonb_typeof(elem->'y') <> 'number'
       or (elem->>'x')::double precision < 0
       or (elem->>'x')::double precision > 1
       or (elem->>'y')::double precision < 0
       or (elem->>'y')::double precision > 1 then
      raise exception 'malformed pick coordinates' using errcode = '23514';
    end if;
    xs := xs || (elem->>'x')::double precision;
    ys := ys || (elem->>'y')::double precision;
  end loop;
end $$;

-- Validate a {v:1, choice:<string|null>} picks payload; return the choice.
create or replace function public.pigskin_picks_choice(p_picks jsonb)
returns text
language plpgsql
immutable
set search_path = public
as $$
declare keys text[];
begin
  if p_picks is null or jsonb_typeof(p_picks) <> 'object' then
    raise exception 'picks required' using errcode = '23514';
  end if;
  if pg_column_size(p_picks) > 4096 then
    raise exception 'picks payload too large' using errcode = '23514';
  end if;
  select array_agg(k order by k) into keys from jsonb_object_keys(p_picks) k;
  if keys is distinct from array['choice','v']
     or jsonb_typeof(p_picks->'v') <> 'number'
     or (p_picks->>'v')::numeric <> 1
     or jsonb_typeof(p_picks->'choice') not in ('string','null')
     or (jsonb_typeof(p_picks->'choice') = 'string'
         and length(p_picks->>'choice') > 200) then
    raise exception 'malformed picks payload' using errcode = '23514';
  end if;
  return p_picks->>'choice';  -- SQL null when choice is JSON null (timeout)
end $$;

-- Extract answer-key coordinates. Modes mirror each app's rowToQuestion:
-- 'strict'  QB targets: array of {x,y} numbers in [0,1], else malformed key
-- 'filter7' OL targets: keep valid [0,1] coords, first 7; non-array = empty
-- 'clamp'   Defensive spots: keep numeric coords clamped to [0,1]
create or replace function public.pigskin_key_xy(
  p_arr jsonb, p_mode text,
  out xs double precision[], out ys double precision[])
language plpgsql
immutable
set search_path = public
as $$
declare
  elem jsonb;
  x double precision;
  y double precision;
begin
  xs := '{}'; ys := '{}';
  if p_mode = 'strict' then
    if p_arr is null or jsonb_typeof(p_arr) <> 'array' then
      raise exception 'answer key malformed' using errcode = '23514';
    end if;
  elsif p_arr is null or jsonb_typeof(p_arr) <> 'array' then
    return;
  end if;
  for elem in select value from jsonb_array_elements(p_arr) loop
    if jsonb_typeof(elem) <> 'object'
       or jsonb_typeof(elem->'x') <> 'number'
       or jsonb_typeof(elem->'y') <> 'number' then
      if p_mode = 'strict' then
        raise exception 'answer key malformed' using errcode = '23514';
      end if;
      continue;
    end if;
    x := (elem->>'x')::double precision;
    y := (elem->>'y')::double precision;
    if p_mode = 'clamp' then
      x := least(1, greatest(0, x));
      y := least(1, greatest(0, y));
    elsif x < 0 or x > 1 or y < 0 or y > 1 then
      if p_mode = 'strict' then
        raise exception 'answer key malformed' using errcode = '23514';
      end if;
      continue;
    end if;
    xs := xs || x;
    ys := ys || y;
    if p_mode = 'filter7' and cardinality(xs) >= 7 then
      return;
    end if;
  end loop;
end $$;

-- Client scoreByTime: full <=1.5s, 0 at/after the window, linear between.
create or replace function public.pigskin_points_by_time(
  p_max numeric, p_t numeric, p_window numeric, p_decay numeric)
returns integer
language sql
immutable
set search_path = public
as $$
  select case
    when p_t <= 1.5 then p_max::integer
    when p_t >= p_window then 0
    else greatest(0, round(p_max * (p_window - p_t) / p_decay))::integer
  end
$$;

-- Perfect bipartite match within 0.065 (OL targets), backtracking n<=7.
create or replace function public.pigskin_match_from(
  px double precision[], py double precision[],
  tx double precision[], ty double precision[],
  p_idx integer, p_used integer)
returns boolean
language plpgsql
immutable
set search_path = public
as $$
declare j integer;
begin
  if p_idx > cardinality(px) then
    return true;
  end if;
  for j in 1 .. cardinality(tx) loop
    if (p_used & (1 << (j - 1))) = 0
       and sqrt((px[p_idx]-tx[j])^2 + (py[p_idx]-ty[j])^2) <= 0.065
       and public.pigskin_match_from(px, py, tx, ty, p_idx + 1,
                                     p_used | (1 << (j - 1))) then
      return true;
    end if;
  end loop;
  return false;
end $$;

create or replace function public.pigskin_perfect_match(
  px double precision[], py double precision[],
  tx double precision[], ty double precision[])
returns boolean
language sql
immutable
set search_path = public
as $$
  select cardinality(px) = cardinality(tx)
     and public.pigskin_match_from(px, py, tx, ty, 1, 0)
$$;

-- Defensive own-position label matching (mirrors normalizePosition /
-- positionMatchesOwn / POSITION_GROUPS in the Defensive app).
create or replace function public.pigskin_normalize_position(p text)
returns text
language sql
immutable
set search_path = public
as $$
  select regexp_replace(upper(coalesce(p, '')), '[^A-Z0-9]', '', 'g')
$$;

create or replace function public.pigskin_position_matches_own(
  p_label text, p_player text)
returns boolean
language plpgsql
immutable
set search_path = public
as $$
declare
  a text := public.pigskin_normalize_position(p_label);
  b text := public.pigskin_normalize_position(p_player);
  grp text[];
  grp_text text;
begin
  if a = '' or b = '' then return false; end if;
  if a = b then return true; end if;
  foreach grp_text in array array[
      'CB,LCB,RCB,CORNER,CORNERBACK,NICKEL,NB',
      'S,FS,SS,SAFETY,FREESAFETY,STRONGSAFETY',
      'LB,ILB,OLB,MLB,MIKE,WILL,SAM,LINEBACKER,MAC,JACK',
      'DL,DE,DT,NT,NOSE,END,TACKLE'] loop
    grp := string_to_array(grp_text, ',');
    if a = any (grp) and b = any (grp)
       and (a in ('CB','S','LB','DL','CORNER','SAFETY','LINEBACKER')
         or b in ('CB','S','LB','DL','CORNER','SAFETY','LINEBACKER')) then
      return true;
    end if;
  end loop;
  return false;
end $$;

-- ---- QB -----------------------------------------------------------------

create or replace function public.qb_results_server_scoring()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  q record;
  d jsonb;
  meta jsonb;
  v_title text;
  read_type text;
  targets jsonb;
  txs double precision[]; tys double precision[];
  pxs double precision[]; pys double precision[];
  clicks integer;
  correct integer := 0;
  matched integer := 0;
  i integer;
  j integer;
begin
  if new.mode not in ('practice','learn','live') then
    raise exception 'invalid result mode' using errcode = '23514';
  end if;
  if new.response_time is null
     or new.response_time < 0 or new.response_time > 7.5 then
    raise exception 'response_time out of window' using errcode = '23514';
  end if;
  if new.question_id is null then
    raise exception 'question_id required for server scoring'
      using errcode = '23514';
  end if;
  select organization_id, detail, title into q
    from public.qb_questions where id = new.question_id;
  if not found then
    raise exception 'question not found' using errcode = '23514';
  end if;
  if q.organization_id is not null
     and q.organization_id <> new.organization_id then
    raise exception 'result question belongs to another organization'
      using errcode = '23514';
  end if;

  d := case when jsonb_typeof(q.detail) = 'object' then q.detail
            else '{}'::jsonb end;
  meta := case when jsonb_typeof(d->'meta') = 'object' then d->'meta' end;
  if meta is null then
    v_title := coalesce(d->>'title', q.title);
    if v_title like 'QBREAD1:%' then
      begin
        meta := substring(v_title from 9)::jsonb;
      exception when others then
        meta := null;
      end;
      -- Mirror readQuestionMeta validation; invalid meta is ignored.
      if meta is not null and (
           jsonb_typeof(meta) <> 'object'
           or coalesce(meta->>'type','') not in ('conflict','defender','progression')
           or jsonb_typeof(meta->'targets') <> 'array'
           or jsonb_array_length(meta->'targets') > 5) then
        meta := null;
      end if;
    end if;
  end if;

  read_type := coalesce(nullif(d->>'type',''), nullif(d->>'readType',''),
                        meta->>'type', 'conflict');
  targets := coalesce(nullif(d->'targets', 'null'::jsonb), meta->'targets');
  if targets is null then
    if d ? 'defender_1_x' and d ? 'defender_1_y'
       and d ? 'defender_2_x' and d ? 'defender_2_y' then
      targets := jsonb_build_array(
        jsonb_build_object('x', d->'defender_1_x', 'y', d->'defender_1_y'),
        jsonb_build_object('x', d->'defender_2_x', 'y', d->'defender_2_y'));
    else
      raise exception 'answer key malformed' using errcode = '23514';
    end if;
  end if;
  select xs, ys into txs, tys from public.pigskin_key_xy(targets, 'strict');
  if cardinality(txs) < 1 or cardinality(txs) > 5 then
    raise exception 'answer key malformed' using errcode = '23514';
  end if;

  if read_type = 'conflict' and cardinality(txs) > 2 then
    raise exception 'answer key malformed' using errcode = '23514';
  end if;
  select xs, ys into pxs, pys from public.pigskin_picks_xy(new.picks, 5);
  clicks := case when read_type = 'progression'
                 then least(5, greatest(1, cardinality(txs)))
                 when read_type = 'conflict'
                 then least(2, cardinality(txs)) else 1 end;
  if cardinality(pxs) > clicks then
    raise exception 'too many picks for question' using errcode = '23514';
  end if;

  if read_type in ('conflict','defender') then
    -- Unordered matching, one target per pick (mirrors matchedTargets):
    -- two taps on the same defender match it only once.
    matched := 0;
    if cardinality(pxs) >= 1 then
      for i in 1 .. cardinality(txs) loop
        if sqrt((pxs[1]-txs[i])^2 + (pys[1]-tys[i])^2) <= 0.065 then
          matched := 1;
          exit;
        end if;
      end loop;
    end if;
    if cardinality(pxs) = 2 and cardinality(txs) = 2 then
      for i in 1 .. 2 loop
        for j in 1 .. 2 loop
          if i <> j
             and sqrt((pxs[1]-txs[i])^2 + (pys[1]-tys[i])^2) <= 0.065
             and sqrt((pxs[2]-txs[j])^2 + (pys[2]-tys[j])^2) <= 0.065 then
            matched := 2;
          end if;
        end loop;
      end loop;
    end if;
    correct := case when read_type = 'defender' or cardinality(txs) <= 1
                    then case when matched >= 1 then 2 else 0 end
                    else matched end;
  else
    -- progression (and any unknown read type, mirroring questionMatch):
    -- ordered taps, every tap within 0.065 of its target.
    if cardinality(pxs) = cardinality(txs) then
      correct := 2;
      for i in 1 .. cardinality(txs) loop
        if sqrt((pxs[i]-txs[i])^2 + (pys[i]-tys[i])^2) > 0.065 then
          correct := 0;
          exit;
        end if;
      end loop;
    end if;
  end if;

  new.correct_count := correct;
  new.points := case
    when correct = 0 then 0
    when new.mode = 'learn' then 500 * correct
    else public.pigskin_points_by_time(500 * correct, new.response_time::numeric,
                                       7.5, 6.0)
  end;
  return new;
end $$;

-- ---- OL -----------------------------------------------------------------

create or replace function public.ol_results_server_scoring()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  q record;
  d jsonb;
  txs double precision[]; tys double precision[];
  pxs double precision[]; pys double precision[];
  v_choice text;
  v_answer text;
  correct integer := 0;
begin
  if new.mode not in ('practice','learn','live') then
    raise exception 'invalid result mode' using errcode = '23514';
  end if;
  if new.response_time is null
     or new.response_time < 0 or new.response_time > 10 then
    raise exception 'response_time out of window' using errcode = '23514';
  end if;
  if new.question_id is null then
    raise exception 'question_id required for server scoring'
      using errcode = '23514';
  end if;
  select organization_id, detail, category, correct_answer into q
    from public.ol_questions where id = new.question_id;
  if not found then
    raise exception 'question not found' using errcode = '23514';
  end if;
  if q.organization_id is not null
     and q.organization_id <> new.organization_id then
    raise exception 'result question belongs to another organization'
      using errcode = '23514';
  end if;

  d := case when jsonb_typeof(q.detail) = 'object' then q.detail
            else '{}'::jsonb end;

  if d->>'answerMode' = 'targets' then
    select xs, ys into txs, tys
      from public.pigskin_key_xy(d->'targets', 'filter7');
    if cardinality(txs) < 1 then
      raise exception 'answer key malformed' using errcode = '23514';
    end if;
    select xs, ys into pxs, pys from public.pigskin_picks_xy(new.picks, 7);
    if cardinality(pxs) > cardinality(txs) then
      raise exception 'too many picks for question' using errcode = '23514';
    end if;
    if public.pigskin_perfect_match(pxs, pys, txs, tys) then
      correct := 1;
    end if;
  else
    v_answer := coalesce(nullif(q.correct_answer, ''),
                         nullif(d->>'correctAnswer', ''));
    if v_answer is null then
      raise exception 'answer key malformed' using errcode = '23514';
    end if;
    v_choice := public.pigskin_picks_choice(new.picks);
    if v_choice is not null and v_choice = v_answer then
      correct := 1;
    end if;
  end if;

  new.correct_count := correct;
  new.points := case
    when correct = 0 then 0
    when new.mode = 'learn' then 1000
    else public.pigskin_points_by_time(1000, new.response_time::numeric, 10, 8.5)
  end;
  return new;
end $$;

-- ---- Defensive ----------------------------------------------------------

create or replace function public.def_results_server_scoring()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  q record;
  d jsonb;
  v_category text;
  txs double precision[]; tys double precision[];
  pxs double precision[]; pys double precision[];
  total integer;
  defender_count integer;
  tol double precision;
  labels text[] := '{}';
  elem jsonb;
  has_plan boolean := false;
  v_position text;
  own_idx integer[] := '{}';
  own_labels text[] := '{}';
  tag_order integer[] := '{}';
  correct integer := 0;
  own_picks integer := 0;
  own_hits integer := 0;
  mate_picks integer := 0;
  mate_hits integer := 0;
  used boolean[];
  best integer;
  best_d double precision;
  dist_d double precision;
  i integer;
  j integer;
begin
  if new.mode not in ('practice','learn','live') then
    raise exception 'invalid result mode' using errcode = '23514';
  end if;
  if new.response_time is null
     or new.response_time < 0 or new.response_time > 20 then
    raise exception 'response_time out of window' using errcode = '23514';
  end if;
  if new.question_id is null then
    raise exception 'question_id required for server scoring'
      using errcode = '23514';
  end if;
  select organization_id, detail, category into q
    from public.def_questions where id = new.question_id;
  if not found then
    raise exception 'question not found' using errcode = '23514';
  end if;
  if q.organization_id is not null
     and q.organization_id <> new.organization_id then
    raise exception 'result question belongs to another organization'
      using errcode = '23514';
  end if;

  d := case when jsonb_typeof(q.detail) = 'object' then q.detail
            else '{}'::jsonb end;
  v_category := coalesce(nullif(q.category, ''),
                         nullif(d->>'category', ''), 'place_the_front');

  select xs, ys into txs, tys
    from public.pigskin_key_xy(d->'defenderSpots', 'clamp');
  total := cardinality(txs);
  if total < 1 or total > 11 then
    raise exception 'answer key malformed' using errcode = '23514';
  end if;

  if jsonb_typeof(d->'defenderCount') = 'number'
     and (d->>'defenderCount')::numeric >= 1 then
    defender_count := round((d->>'defenderCount')::numeric)::integer;
  else
    defender_count := case when v_category = 'place_the_secondary'
                           then 8 else 7 end;
  end if;
  tol := case when jsonb_typeof(d->'tolerance') = 'number'
                   and (d->>'tolerance')::double precision > 0
              then (d->>'tolerance')::double precision
              else 0.045 end;

  select xs, ys into pxs, pys from public.pigskin_picks_xy(new.picks, 11);
  if cardinality(pxs) > defender_count then
    raise exception 'too many picks for question' using errcode = '23514';
  end if;

  -- Spot labels: detail.spotLabels if an array, else each spot's label
  -- (parallel to the filtered spots, mirroring rowToQuestion).
  if jsonb_typeof(d->'spotLabels') = 'array' then
    for elem in select value from jsonb_array_elements(d->'spotLabels') loop
      if jsonb_typeof(elem) in ('object','array') then
        raise exception 'answer key malformed' using errcode = '23514';
      end if;
      labels := labels || upper(trim(coalesce(elem #>> '{}', '')));
    end loop;
  elsif jsonb_typeof(d->'defenderSpots') = 'array' then
    for elem in select value from jsonb_array_elements(d->'defenderSpots') loop
      if jsonb_typeof(elem) = 'object'
         and jsonb_typeof(elem->'x') = 'number'
         and jsonb_typeof(elem->'y') = 'number' then
        if jsonb_typeof(elem->'label') in ('object','array') then
          raise exception 'answer key malformed' using errcode = '23514';
        end if;
        labels := labels || upper(trim(coalesce(elem->>'label', '')));
      end if;
    end loop;
  end if;

  has_plan := v_category = 'place_the_secondary'
              and cardinality(labels) >= total
              and not exists (select 1 from unnest(labels[1:total]) l
                               where l = '');

  if has_plan then
    select position into v_position
      from public.player_identities
     where user_id = new.player_user_id
       and organization_id = new.organization_id
       and app = 'def'
     limit 1;
    if found then
      v_position := coalesce(nullif(v_position, ''), 'Player');
    else
      v_position := '';
    end if;
    for i in 1 .. total loop
      if public.pigskin_position_matches_own(labels[i], v_position) then
        own_idx := own_idx || i;
      end if;
    end loop;
    for i in 1 .. total loop
      if not (i = any (own_idx)) then
        tag_order := tag_order || i;
      end if;
    end loop;
    tag_order := tag_order || own_idx;

    for i in 1 .. cardinality(pxs) loop
      j := tag_order[i];
      if j = any (own_idx) then
        own_picks := own_picks + 1;
        own_labels := own_labels || labels[j];
      else
        mate_picks := mate_picks + 1;
      end if;
      if sqrt((pxs[i]-txs[j])^2 + (pys[i]-tys[j])^2) <= tol + 1e-9 then
        correct := correct + 1;
        if j = any (own_idx) then
          own_hits := own_hits + 1;
        else
          mate_hits := mate_hits + 1;
        end if;
      end if;
    end loop;

    new.own_position_correct := case when own_picks > 0
                                     then own_hits = own_picks end;
    -- Client ownLabel joins the labels of own spots actually tagged
    -- (partial placements may not reach them), else the player position.
    new.own_position_label := case
      when cardinality(own_labels) > 0 then array_to_string(own_labels, '/')
      else upper(trim(v_position))
    end;
    new.teammates_correct := mate_hits;
    new.teammates_total := mate_picks;
  else
    used := array_fill(false, array[total]);
    for i in 1 .. cardinality(pxs) loop
      best := -1;
      best_d := 'Infinity'::double precision;
      for j in 1 .. total loop
        if not used[j] then
          dist_d := sqrt((pxs[i]-txs[j])^2 + (pys[i]-tys[j])^2);
          if dist_d < best_d then
            best_d := dist_d;
            best := j;
          end if;
        end if;
      end loop;
      if best > 0 and best_d <= tol + 1e-9 then
        used[best] := true;
        correct := correct + 1;
      end if;
    end loop;
    new.own_position_correct := null;
    new.own_position_label := null;
    new.teammates_correct := null;
    new.teammates_total := null;
  end if;

  new.correct_count := correct::numeric / total;
  new.points := round(1000::numeric * correct / total)::integer;
  return new;
end $$;

-- Direct calls to trigger functions error out; authenticated keeps
-- EXECUTE so trigger invocation can never be privilege-blocked.
-- Helpers are pure validation/math with no data access.
revoke all on function public.pigskin_picks_xy(jsonb, integer) from public, anon;
revoke all on function public.pigskin_picks_choice(jsonb) from public, anon;
revoke all on function public.pigskin_key_xy(jsonb, text) from public, anon;
revoke all on function public.pigskin_points_by_time(numeric, numeric, numeric, numeric) from public, anon;
revoke all on function public.pigskin_match_from(double precision[], double precision[], double precision[], double precision[], integer, integer) from public, anon;
revoke all on function public.pigskin_perfect_match(double precision[], double precision[], double precision[], double precision[]) from public, anon;
revoke all on function public.pigskin_normalize_position(text) from public, anon;
revoke all on function public.pigskin_position_matches_own(text, text) from public, anon;
revoke all on function public.qb_results_server_scoring() from public, anon;
revoke all on function public.ol_results_server_scoring() from public, anon;
revoke all on function public.def_results_server_scoring() from public, anon;
grant execute on function public.pigskin_picks_xy(jsonb, integer) to authenticated;
grant execute on function public.pigskin_picks_choice(jsonb) to authenticated;
grant execute on function public.pigskin_key_xy(jsonb, text) to authenticated;
grant execute on function public.pigskin_points_by_time(numeric, numeric, numeric, numeric) to authenticated;
grant execute on function public.pigskin_match_from(double precision[], double precision[], double precision[], double precision[], integer, integer) to authenticated;
grant execute on function public.pigskin_perfect_match(double precision[], double precision[], double precision[], double precision[]) to authenticated;
grant execute on function public.pigskin_normalize_position(text) to authenticated;
grant execute on function public.pigskin_position_matches_own(text, text) to authenticated;
grant execute on function public.qb_results_server_scoring() to authenticated;
grant execute on function public.ol_results_server_scoring() to authenticated;
grant execute on function public.def_results_server_scoring() to authenticated;

-- UPDATE OF includes correct_count/points (and alignment columns) so a
-- direct tamper update recomputes from picks instead of sticking.
-- Legacy rows have picks null: touching those columns on a legacy row
-- is rejected (fail-closed); untouched legacy rows are unaffected.
drop trigger if exists qb_results_server_scoring on public.qb_results;
create trigger qb_results_server_scoring
  before insert or update of picks, question_id, mode, response_time,
    organization_id, player_user_id, correct_count, points
  on public.qb_results
  for each row execute function public.qb_results_server_scoring();

drop trigger if exists ol_results_server_scoring on public.ol_results;
create trigger ol_results_server_scoring
  before insert or update of picks, question_id, mode, response_time,
    organization_id, player_user_id, correct_count, points
  on public.ol_results
  for each row execute function public.ol_results_server_scoring();

drop trigger if exists def_results_server_scoring on public.def_results;
create trigger def_results_server_scoring
  before insert or update of picks, question_id, mode, response_time,
    organization_id, player_user_id, correct_count, points,
    own_position_correct, own_position_label,
    teammates_correct, teammates_total
  on public.def_results
  for each row execute function public.def_results_server_scoring();

-- In-transaction verification: 3 triggers + 3 picks columns present.
do $$
declare n bigint;
begin
  select count(*) into n from pg_trigger
   where tgname in ('qb_results_server_scoring','ol_results_server_scoring',
                    'def_results_server_scoring')
     and not tgisinternal;
  if n <> 3 then
    raise exception 'expected 3 server-scoring triggers, found %', n;
  end if;
  select count(*) into n from information_schema.columns
   where table_schema = 'public' and column_name = 'picks'
     and table_name in ('qb_results','ol_results','def_results');
  if n <> 3 then
    raise exception 'expected 3 picks columns, found %', n;
  end if;
end $$;

commit;
