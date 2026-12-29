-- Phase 2: answer-key withholding -- Dec 29, 2026 loop run
-- NOT applied. Blocker: Tommy exact override. This set stacks on top of
-- the pending sets and must deploy AFTER them functionally (prechecks
-- below abort unless live-room-participants, live-room-host-events and
-- server-scoring SQL are already applied): admin-practice-not-saved.patch
-- + results-org-binding-fix.sql + results-points-time-fix.sql +
-- live-room-participants set + live-room-host-events set +
-- server-scoring set, then this SQL immediately before
-- answer-key-withholding.patch, all three apps in one window, no live
-- room open. Run as founder in Supabase pigskin-varsity
-- (oexwdevhpxakuahzadsl) SQL Editor. Fail-closed: any precheck violation
-- aborts the whole transaction, nothing changes.
--
-- Problem (residual named in server-scoring-fix.sql header): server
-- scoring recomputes from picks, but the answer key still ships to
-- players before they answer -- question reads are select('*') for
-- granted players (detail.targets / QBREAD1 title meta / defender_*
-- fields, OL correct_answer + detail.targets/correctAnswer, Defensive
-- detail.defenderSpots + original frame path), and live start-snap /
-- reveal payloads carry the same key (plus Defensive originalImage) to
-- every room participant, including players who have not locked. A
-- determined player can copy perfect picks without playing.
--
-- Fix, four parts:
-- 1. Base-table question SELECT becomes staff/admin only. The two known
--    SELECT policies per table ("Org members read QB/OL/DEF questions"
--    and pigskin_school_bank_read_v1, names/expressions verified live
--    Dec 27-28, 2026) lose their player-identity and null-org clauses.
--    Staff of the org and Pigskin admins keep full rows, so Coach Setup
--    authoring/editing is unchanged. In-transaction verification aborts
--    if any other permissive SELECT/ALL policy on the question tables
--    still references a player clause.
-- 2. public.pigskin_player_questions(p_app, p_organization_id) returns
--    player-safe question rows (same shape rowToQuestion consumes) built
--    from an allowlist: stimulus image refs, name/heading/category/
--    read type, availability/status/library, opponent, OL choices (the
--    options, never which is correct), Defensive erased frame +
--    defenderCount + spotLabels (position labels only -- the alignment
--    prompt sequence players already see; no coordinates), and counts
--    (keyCount/targetCount) so the client knows how many taps/dots a
--    question needs without seeing where they go. Withheld: QB targets
--    (detail, meta and QBREAD1 title encodings, defender_* fields), OL
--    targets + correct answer, Defensive defenderSpots + original
--    frame refs (image_url/detail.imagePath are replaced by the erased
--    frame). The RPC returns stripped rows to everyone, staff included;
--    it never returns key material. Access: Pigskin admin, staff of the
--    org, or is_org_player(org, app) -- granted-app-only and
--    cross-school isolation preserved; anyone else gets zero rows,
--    mirroring RLS. Null-org demo questions are no longer readable by
--    players at the base table and are not returned here (parity with
--    today's client, which loads only the current org's bank).
-- 3. public.pigskin_reveal_answer(p_app, p_question_id, p_session_id,
--    p_round_token) returns the key plus the server-scored result, gated
--    on an existing saved result:
--    * practice/learn: caller's own practice/learn result for that
--      question in the last 20 minutes, and the caller is not currently
--      a participant in an open live room for that org/app (so an old
--      practice result cannot unlock a key mid-live-room);
--    * live: caller's own live result for that question in that session
--      AND the host reveal event for that round already exists (so a
--      locked player cannot fetch the key early and tell teammates);
--    * staff of the question's org / Pigskin admin: anytime (they hold
--      full rows already; score fields are null unless a qualifying own
--      result exists, e.g. admin playing under a player profile).
--    Anything else returns null. Practice/Learn feedback and live reveal
--    therefore keep working, after the answer is saved.
-- 4. Live payload + timing guards:
--    * answer_key_payload_guard on live_room_events rejects any
--      start-snap/reveal/game-over payload carrying targets,
--      correctAnswer, defenderSpots, originalImage or meta (top level
--      or inside question), so key material can never persist in an
--      event row readable by non-locked participants. spotLabels stay
--      allowed (labels only, needed for alignment prompts).
--    * answer_key_live_window_guard on qb/ol/def_results (BEFORE
--      INSERT, name sorts before the server-scoring triggers so the
--      response_time floor lands before points are recomputed): a live
--      result must match a released start-snap event for that
--      session+question, must arrive by start + 6.9s (900ms lead + 3s
--      play call + 3s look) + answer window (QB 7.5 / OL 10 / DEF 20)
--      + 15s grace, must not arrive more than 5s after the round's
--      reveal event, and response_time is raised to a server floor of
--      (elapsed since the answer window opened - 2.0s allowance for
--      lead/latency/clock skew), capped at the window. Claiming a fast
--      time after using the whole window no longer earns full decay
--      points; honest claims are untouched because the floor sits 2s
--      under true elapsed. Practice/learn response_time stays
--      client-reported (no server start reference; a per-snap start
--      token was considered and deferred -- it adds an RPC to every
--      practice snap and a new save-failure mode for flaky gym wifi;
--      Learn is full-points by design and timed-practice time-claiming
--      via direct API remains a named residual).
--
-- Backward compatibility (fail-closed, same shape as server-scoring):
-- applying this SQL before the client patch leaves old player clients
-- with an empty bank (base-table SELECT returns no rows) and old host
-- clients unable to release snaps (payload guard rejects key-carrying
-- start-snaps with a visible host failure). Shipping the client first
-- leaves players calling RPCs that do not exist yet (empty bank).
-- Either gap is visible, neither leaks; keep it to minutes, no live
-- room. Staff/authoring screens work in both gaps.
--
-- Honest residuals:
-- * Sacrifice-a-rep: a player can save a garbage practice rep, reveal
--   the key through the gate, and re-answer perfectly. Feedback after
--   any honest rep shows the same key, so the gate cannot distinguish
--   study from gaming without a product rule (e.g. board counts first
--   attempt per question per day -- not in this set). Live is closed
--   against this by the session+reveal-event gate, the unique live
--   result, and the insert window above.
-- * Defensive spotLabels sequence (prompt order) and the wide-angle
--   image remain player-visible by design ("players see both angles");
--   a coach who uploads an unerased wide angle shows defenders in it.
-- * Original-frame storage paths for existing Defensive questions were
--   already delivered to current players before this set; paths carry
--   a UUID and are not guessable, but a player who saved one can still
--   fetch it under granted-app storage RLS. Closing that needs a
--   storage-policy change keyed on the -erased-/-wide- filename markers
--   after a live policy read -- separate set, not drafted blind here.
-- * Results UPDATE is admin-ALL-only per the Dec 28, 2026 live audit,
--   so players cannot edit picks after reveal; re-verify with the
--   pre-apply query below. If that ever changes, this set needs an
--   update guard twin.
-- * Coach question-list cosmetics for stripped rows (targets/spots
--   counts in list text) show 0 for players; coach view is staff-only
--   and staff load full rows, so no coach screen changes.
--
-- Pre-apply verification queries (read-only; run first, stop and report
-- on surprises instead of forcing):
--   select tablename, policyname, cmd, qual from pg_policies
--    where schemaname='public'
--      and tablename in ('qb_questions','ol_questions','def_questions')
--      and cmd in ('SELECT','ALL') order by 1,2;
--   -- expect the two known SELECT policies per table (player clauses
--   -- present) plus staff/admin write policies; anything else that
--   -- grants players read must be understood before applying.
--   select tablename, policyname, cmd, qual from pg_policies
--    where schemaname='public'
--      and tablename in ('qb_results','ol_results','def_results')
--      and cmd in ('UPDATE','ALL') order by 1,2;
--   -- expect UPDATE admin-ALL only (no player-own update path).
--   select tgname from pg_trigger where not tgisinternal
--     and tgname in ('qb_results_server_scoring',
--       'ol_results_server_scoring','def_results_server_scoring',
--       'live_room_events_guard');
--   -- expect all four (pending sets applied first).
--
-- After-apply reps: ordinary North player in all three apps loads the
-- bank (counts match coach view), timed + Learn reps save and show
-- feedback with the key only after saving; direct API select on
-- qb/ol/def_questions as that player returns zero rows; reveal RPC
-- before answering returns null; South player cannot load North bank
-- or reveal North key; QB-only player gets zero OL/Defensive rows;
-- coach still opens Coach Setup, sees/edits targets/spots, saves;
-- admin demo practice still shows feedback and does not save; North
-- live room: start-snap payload has no targets/spots/originalImage,
-- player locks, host reveal shows key + server points, a second player
-- who never locked sees no key in the reveal event row, late live
-- insert after reveal+5s is rejected, claimed-fast-after-full-window
-- live result is stored with the floored response_time; South
-- branding/isolation unchanged; signed-out sees no bank.

begin;

-- Prechecks: dependencies, helper functions, policies, columns. Any
-- miss aborts instead of half-applying.
do $$
declare
  missing text;
begin
  select string_agg(req, ', ' order by req) into missing
    from unnest(array[
      'is_pigskin_admin()','org_role_in()','is_org_player()'
    ]) as req
   where not exists (
     select 1 from pg_proc p
      where p.pronamespace = 'public'::regnamespace
        and p.proname = split_part(req, '(', 1));
  if missing is not null then
    raise exception 'answer-key precheck missing helper functions: %', missing;
  end if;

  select string_agg(req, ', ' order by req) into missing
    from unnest(array['live_room_participants','live_room_events']) as req
   where not exists (
     select 1 from information_schema.tables t
      where t.table_schema = 'public' and t.table_name = req);
  if missing is not null then
    raise exception
      'answer-key precheck missing tables (deploy participants/host-events SQL first): %',
      missing;
  end if;

  select string_agg(req, ', ' order by req) into missing
    from unnest(array[
      'qb_results_server_scoring','ol_results_server_scoring',
      'def_results_server_scoring','live_room_events_guard'
    ]) as req
   where not exists (
     select 1 from pg_trigger tg
      where tg.tgname = req and not tg.tgisinternal);
  if missing is not null then
    raise exception
      'answer-key precheck missing triggers (deploy pending SQL first): %',
      missing;
  end if;

  select string_agg(req.tbl || ' policy "' || req.pol || '"', ', '
                    order by req.tbl, req.pol)
    into missing
    from (values
      ('qb_questions','Org members read QB questions'),
      ('qb_questions','pigskin_school_bank_read_v1'),
      ('ol_questions','Org members read OL questions'),
      ('ol_questions','pigskin_school_bank_read_v1'),
      ('def_questions','Org members read DEF questions'),
      ('def_questions','pigskin_school_bank_read_v1')
    ) as req(tbl, pol)
   where not exists (
     select 1 from pg_policies pp
      where pp.schemaname = 'public'
        and pp.tablename = req.tbl
        and pp.policyname = req.pol
        and pp.cmd = 'SELECT');
  if missing is not null then
    raise exception 'answer-key precheck missing SELECT policies: %', missing;
  end if;

  select string_agg(req.tbl || '.' || req.col, ', ' order by req.tbl, req.col)
    into missing
    from (values
      ('qb_questions','id'),('qb_questions','organization_id'),
      ('qb_questions','detail'),
      ('qb_questions','opponent'),('qb_questions','image_url'),
      ('qb_questions','library_status'),('qb_questions','created_at'),
      ('ol_questions','id'),('ol_questions','organization_id'),
      ('ol_questions','detail'),('ol_questions','category'),
      ('ol_questions','correct_answer'),('ol_questions','opponent'),
      ('ol_questions','image_url'),('ol_questions','library_status'),
      ('ol_questions','created_at'),
      ('def_questions','id'),('def_questions','organization_id'),
      ('def_questions','detail'),('def_questions','category'),
      ('def_questions','correct_answer'),('def_questions','opponent'),
      ('def_questions','image_url'),('def_questions','library_status'),
      ('def_questions','created_at'),
      ('qb_results','organization_id'),('qb_results','player_user_id'),
      ('qb_results','session_id'),('qb_results','question_id'),
      ('qb_results','mode'),('qb_results','correct_count'),
      ('qb_results','response_time'),('qb_results','points'),
      ('qb_results','played_at'),
      ('ol_results','organization_id'),('ol_results','player_user_id'),
      ('ol_results','session_id'),('ol_results','question_id'),
      ('ol_results','mode'),('ol_results','correct_count'),
      ('ol_results','response_time'),('ol_results','points'),
      ('ol_results','played_at'),
      ('def_results','organization_id'),('def_results','player_user_id'),
      ('def_results','session_id'),('def_results','question_id'),
      ('def_results','mode'),('def_results','correct_count'),
      ('def_results','response_time'),('def_results','points'),
      ('def_results','played_at'),
      ('live_room_events','session_id'),('live_room_events','app'),
      ('live_room_events','event_type'),('live_room_events','round_token'),
      ('live_room_events','payload'),('live_room_events','created_at'),
      ('live_room_participants','session_id'),
      ('live_room_participants','user_id'),
      ('game_sessions','id'),('game_sessions','organization_id'),
      ('game_sessions','app'),('game_sessions','status')
    ) as req(tbl, col)
   where not exists (
     select 1 from information_schema.columns c
      where c.table_schema = 'public'
        and c.table_name = req.tbl
        and c.column_name = req.col);
  if missing is not null then
    raise exception 'answer-key precheck missing columns: %', missing;
  end if;
end $$;

-- ---- internal helpers (never callable by clients) -----------------------

create or replace function public.pigskin_detail_obj(p_detail jsonb)
returns jsonb
language sql
immutable
set search_path = public
as $$
  select case when jsonb_typeof(p_detail) = 'object' then p_detail
              else '{}'::jsonb end
$$;

-- Resolve the QB answer key exactly where the client/server-scoring
-- trigger resolve it: detail.targets, else detail.meta targets, else
-- QBREAD1 title meta targets, else detail defender_1/defender_2 fields.
-- Returns the targets array or null. Internal only: callers are the
-- security-definer RPCs below, and the player-questions RPC uses only
-- its length.
create or replace function public.pigskin_qb_key_targets(
  p_detail jsonb, p_title text)
returns jsonb
language plpgsql
immutable
set search_path = public
as $$
declare
  d jsonb := public.pigskin_detail_obj(p_detail);
  meta jsonb;
  v_title text;
  targets jsonb;
begin
  meta := case when jsonb_typeof(d->'meta') = 'object' then d->'meta' end;
  if meta is null then
    v_title := coalesce(d->>'title', p_title);
    if v_title like 'QBREAD1:%' then
      begin
        meta := substring(v_title from 9)::jsonb;
      exception when others then
        meta := null;
      end;
      if meta is not null and (
           jsonb_typeof(meta) <> 'object'
           or coalesce(meta->>'type','') not in ('conflict','defender','progression')
           or jsonb_typeof(meta->'targets') <> 'array'
           or (case when jsonb_typeof(meta->'targets') = 'array'
                    then jsonb_array_length(meta->'targets') else 0 end) > 5) then
        meta := null;
      end if;
    end if;
  end if;
  targets := coalesce(nullif(d->'targets', 'null'::jsonb), meta->'targets');
  if targets is null
     and d ? 'defender_1_x' and d ? 'defender_1_y'
     and d ? 'defender_2_x' and d ? 'defender_2_y' then
    targets := jsonb_build_array(
      jsonb_build_object('x', d->'defender_1_x', 'y', d->'defender_1_y',
                         'radius', coalesce(d->'defender_1_radius', '0.065'::jsonb)),
      jsonb_build_object('x', d->'defender_2_x', 'y', d->'defender_2_y',
                         'radius', coalesce(d->'defender_2_radius', '0.065'::jsonb)));
  end if;
  if jsonb_typeof(targets) <> 'array' then
    return null;
  end if;
  return targets;
end $$;


-- Validated QBREAD1/meta object for a QB question, or null. Internal
-- only; the player RPC reads type/targetCount/name from it, never
-- targets.
create or replace function public.pigskin_qb_meta(
  p_detail jsonb, p_title text)
returns jsonb
language plpgsql
immutable
set search_path = public
as $$
declare
  d jsonb := public.pigskin_detail_obj(p_detail);
  meta jsonb;
  v_title text;
begin
  meta := case when jsonb_typeof(d->'meta') = 'object' then d->'meta' end;
  if meta is null then
    v_title := coalesce(d->>'title', p_title);
    if v_title like 'QBREAD1:%' then
      begin
        meta := substring(v_title from 9)::jsonb;
      exception when others then
        meta := null;
      end;
    end if;
  end if;
  if meta is not null and (
       jsonb_typeof(meta) <> 'object'
       or coalesce(meta->>'type','') not in ('conflict','defender','progression')
       or jsonb_typeof(meta->'targets') <> 'array'
       or (case when jsonb_typeof(meta->'targets') = 'array'
                then jsonb_array_length(meta->'targets') else 0 end) > 5) then
    return null;
  end if;
  return meta;
end $$;

revoke all on function public.pigskin_detail_obj(jsonb)
  from public, anon, authenticated;
revoke all on function public.pigskin_qb_key_targets(jsonb, text)
  from public, anon, authenticated;
revoke all on function public.pigskin_qb_meta(jsonb, text)
  from public, anon, authenticated;

-- ---- player-safe question reads -----------------------------------------
-- Returns stripped rows shaped like the base tables so rowToQuestion in
-- each app consumes them unchanged (detail.keyWithheld=true marks the
-- shape). Never returns key material to anyone; staff authoring reads
-- the base table under the staff policies below.
create or replace function public.pigskin_player_questions(
  p_app text, p_organization_id uuid)
returns setof jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if auth.uid() is null
     or p_app not in ('qb','ol','def')
     or p_organization_id is null then
    return;
  end if;
  if not (public.is_pigskin_admin()
          or public.org_role_in(p_organization_id,
                                array['owner','admin','coach'])
          or public.is_org_player(p_organization_id, p_app)) then
    return;
  end if;

  if p_app = 'qb' then
    return query
    select jsonb_build_object(
      'id', q.id,
      'organization_id', q.organization_id,
      -- Sanitized: raw title can be a QBREAD1 meta encoding of the key.
      'title', coalesce(nullif(public.pigskin_detail_obj(q.detail)->>'name',''),
                        nullif(public.pigskin_qb_meta(q.detail, (q.detail->>'title'))->>'name',''),
                        'Question'),
      'opponent', q.opponent,
      'image_url', q.image_url,
      'library_status', q.library_status,
      'created_at', q.created_at,
      'detail', jsonb_strip_nulls(jsonb_build_object(
        'keyWithheld', true,
        'keyCount', coalesce(jsonb_array_length(
          public.pigskin_qb_key_targets(q.detail, (q.detail->>'title'))), 0),
        'unit', public.pigskin_detail_obj(q.detail)->'unit',
        'name', coalesce(nullif(public.pigskin_detail_obj(q.detail)->>'name',''),
                         nullif(public.pigskin_qb_meta(q.detail, (q.detail->>'title'))->>'name',''),
                         'Question'),
        'type', coalesce(nullif(public.pigskin_detail_obj(q.detail)->>'type',''),
                         nullif(public.pigskin_detail_obj(q.detail)->>'readType',''),
                         nullif(public.pigskin_qb_meta(q.detail, (q.detail->>'title'))->>'type',''),
                         'conflict'),
        'heading', public.pigskin_detail_obj(q.detail)->>'heading',
        'direction', public.pigskin_detail_obj(q.detail)->>'direction',
        'targetCount', coalesce(
          case when jsonb_typeof(
                      public.pigskin_detail_obj(q.detail)->'targetCount')
                    = 'number'
               then (public.pigskin_detail_obj(q.detail)->>'targetCount')::integer
               end,
          case when jsonb_typeof(
                      public.pigskin_qb_meta(q.detail, (q.detail->>'title'))->'targetCount')
                    = 'number'
               then (public.pigskin_qb_meta(q.detail, (q.detail->>'title'))
                       ->>'targetCount')::integer
               end),
        'availability', public.pigskin_detail_obj(q.detail)->>'availability',
        'status', public.pigskin_detail_obj(q.detail)->>'status',
        'opponent', public.pigskin_detail_obj(q.detail)->>'opponent',
        'imagePath', public.pigskin_detail_obj(q.detail)->>'imagePath',
        'wideImagePath', public.pigskin_detail_obj(q.detail)->>'wideImagePath'
      ))
    )
    from public.qb_questions q
    where q.organization_id = p_organization_id
    order by q.created_at desc;
    return;
  end if;

  if p_app = 'ol' then
    return query
    select jsonb_build_object(
      'id', q.id,
      'organization_id', q.organization_id,
      'title', coalesce(nullif(public.pigskin_detail_obj(q.detail)->>'name',''),
                        nullif(public.pigskin_qb_meta(q.detail, (q.detail->>'title'))->>'name',''),
                        'Question'),
      'category', q.category,
      'correct_answer', '',
      'opponent', q.opponent,
      'image_url', q.image_url,
      'library_status', q.library_status,
      'created_at', q.created_at,
      'detail', jsonb_strip_nulls(jsonb_build_object(
        'keyWithheld', true,
        -- Valid target count only (mirrors rowToQuestion filtering,
        -- first 7); coordinates never leave the server.
        'keyCount', least(7, (
          select count(*)::integer
            from jsonb_array_elements(
                   case when jsonb_typeof(
                          public.pigskin_detail_obj(q.detail)->'targets')
                        = 'array'
                        then public.pigskin_detail_obj(q.detail)->'targets'
                        else '[]'::jsonb end) as e
           where jsonb_typeof(e->'x') = 'number'
             and jsonb_typeof(e->'y') = 'number'
             and (e->>'x')::numeric between 0 and 1
             and (e->>'y')::numeric between 0 and 1)),
        'targetCount', least(7, (
          select count(*)::integer
            from jsonb_array_elements(
                   case when jsonb_typeof(
                          public.pigskin_detail_obj(q.detail)->'targets')
                        = 'array'
                        then public.pigskin_detail_obj(q.detail)->'targets'
                        else '[]'::jsonb end) as e
           where jsonb_typeof(e->'x') = 'number'
             and jsonb_typeof(e->'y') = 'number'
             and (e->>'x')::numeric between 0 and 1
             and (e->>'y')::numeric between 0 and 1)),
        'name', coalesce(nullif(public.pigskin_detail_obj(q.detail)->>'name',''),
                         'Question'),
        'category', public.pigskin_detail_obj(q.detail)->>'category',
        'answerMode', case
          when public.pigskin_detail_obj(q.detail)->>'answerMode' = 'targets'
          then 'targets' else 'choices' end,
        'choices', case
          when jsonb_typeof(public.pigskin_detail_obj(q.detail)->'choices')
               = 'array'
          then public.pigskin_detail_obj(q.detail)->'choices'
          else '[]'::jsonb end,
        'heading', public.pigskin_detail_obj(q.detail)->>'heading',
        'availability', public.pigskin_detail_obj(q.detail)->>'availability',
        'status', public.pigskin_detail_obj(q.detail)->>'status',
        'opponent', public.pigskin_detail_obj(q.detail)->>'opponent',
        'imagePath', public.pigskin_detail_obj(q.detail)->>'imagePath',
        'wideImagePath', public.pigskin_detail_obj(q.detail)->>'wideImagePath'
      ))
    )
    from public.ol_questions q
    where q.organization_id = p_organization_id
    order by q.created_at desc;
    return;
  end if;

  -- Defensive: original frame refs withheld; the erased frame is the
  -- stimulus. spotLabels (position labels, no coordinates) stay so the
  -- alignment prompt sequence works; defenderSpots never leave.
  return query
  select jsonb_build_object(
    'id', q.id,
    'organization_id', q.organization_id,
    'title', coalesce(nullif(public.pigskin_detail_obj(q.detail)->>'name',''),
                      'Question'),
    'category', q.category,
    'correct_answer', '',
    'opponent', q.opponent,
    'image_url', public.pigskin_detail_obj(q.detail)->>'erasedImagePath',
    'library_status', q.library_status,
    'created_at', q.created_at,
    'detail', jsonb_strip_nulls(jsonb_build_object(
      'keyWithheld', true,
      'keyCount', (
        select count(*)::integer
          from jsonb_array_elements(
                 case when jsonb_typeof(
                        public.pigskin_detail_obj(q.detail)->'defenderSpots')
                      = 'array'
                      then public.pigskin_detail_obj(q.detail)->'defenderSpots'
                      else '[]'::jsonb end) as e
         where jsonb_typeof(e->'x') = 'number'
           and jsonb_typeof(e->'y') = 'number'),
      'name', coalesce(nullif(public.pigskin_detail_obj(q.detail)->>'name',''),
                       'Question'),
      'category', public.pigskin_detail_obj(q.detail)->>'category',
      'heading', public.pigskin_detail_obj(q.detail)->>'heading',
      'availability', public.pigskin_detail_obj(q.detail)->>'availability',
      'status', public.pigskin_detail_obj(q.detail)->>'status',
      'opponent', public.pigskin_detail_obj(q.detail)->>'opponent',
      'erasedImagePath',
        public.pigskin_detail_obj(q.detail)->>'erasedImagePath',
      'wideImagePath', public.pigskin_detail_obj(q.detail)->>'wideImagePath',
      'defenderCount', case
        when jsonb_typeof(public.pigskin_detail_obj(q.detail)->'defenderCount')
             = 'number'
        then (public.pigskin_detail_obj(q.detail)->>'defenderCount')::integer
        end,
      'tolerance', case
        when jsonb_typeof(public.pigskin_detail_obj(q.detail)->'tolerance')
             = 'number'
        then (public.pigskin_detail_obj(q.detail)->>'tolerance')::numeric
        end,
      'spotLabels', case
        when jsonb_typeof(public.pigskin_detail_obj(q.detail)->'spotLabels')
             = 'array'
        then (select coalesce(jsonb_agg(left(coalesce(v,''), 20)
                                         order by ord), '[]'::jsonb)
                from (select e.value #>> '{}' as v, e.ordinality as ord
                        from jsonb_array_elements(
                               public.pigskin_detail_obj(q.detail)
                                 ->'spotLabels')
                             with ordinality as e
                       order by e.ordinality
                       limit 11) s)
        when jsonb_typeof(public.pigskin_detail_obj(q.detail)->'defenderSpots')
             = 'array'
        then (select coalesce(jsonb_agg(left(coalesce(v,''), 20)
                                         order by ord), '[]'::jsonb)
                from (select e.value->>'label' as v, e.ordinality as ord
                        from jsonb_array_elements(
                               public.pigskin_detail_obj(q.detail)
                                 ->'defenderSpots')
                             with ordinality as e
                       order by e.ordinality
                       limit 11) s)
        else '[]'::jsonb end
    ))
  )
  from public.def_questions q
  where q.organization_id = p_organization_id
  order by q.created_at desc;
  return;
end $$;

revoke all on function public.pigskin_player_questions(text, uuid)
  from public, anon;
grant execute on function public.pigskin_player_questions(text, uuid)
  to authenticated;

-- ---- reveal-answer RPC ---------------------------------------------------
-- Returns {app, question_id, correct_count, points, response_time, mode,
-- key:{...}} or null. Gate: qualifying own saved result (see header) or
-- staff/admin. correct_count/points/response_time come from the saved
-- (server-scored) result row, never from the caller.
create or replace function public.pigskin_reveal_answer(
  p_app text,
  p_question_id bigint,
  p_session_id uuid default null,
  p_round_token text default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  q_org uuid;
  q_detail jsonb;
  q_title text;
  q_category text;
  q_correct_answer text;
  q_image_url text;
  v_staff boolean := false;
  v_table text;
  r_correct numeric;
  r_points integer;
  r_time numeric;
  r_mode text;
  r_org uuid;
  v_key jsonb;
begin
  if v_uid is null or p_app not in ('qb','ol','def')
     or p_question_id is null then
    return null;
  end if;

  if p_app = 'qb' then
    select organization_id, detail, detail->>'title' into q_org, q_detail, q_title
      from public.qb_questions where id = p_question_id;
    v_table := 'qb_results';
  elsif p_app = 'ol' then
    select organization_id, detail, category, correct_answer
      into q_org, q_detail, q_category, q_correct_answer
      from public.ol_questions where id = p_question_id;
    v_table := 'ol_results';
  else
    select organization_id, detail, category, correct_answer, image_url
      into q_org, q_detail, q_category, q_correct_answer, q_image_url
      from public.def_questions where id = p_question_id;
    v_table := 'def_results';
  end if;
  if not found then
    return null;
  end if;
  q_detail := public.pigskin_detail_obj(q_detail);
  v_staff := public.is_pigskin_admin()
    or (q_org is not null
        and public.org_role_in(q_org, array['owner','admin','coach']));

  -- Latest qualifying own result. Table name comes from the whitelist
  -- above, never from caller input.
  execute format(
    'select correct_count, points, response_time, mode, organization_id
       from public.%I
      where player_user_id = $1
        and question_id = $2
        and (($3::uuid is null
              and mode in (''practice'',''learn'')
              and played_at >= now() - interval ''20 minutes''
              and played_at <= now() + interval ''1 minute'')
             or ($3::uuid is not null
                 and mode = ''live''
                 and session_id = $3))
      order by played_at desc
      limit 1', v_table)
    into r_correct, r_points, r_time, r_mode, r_org
    using v_uid, p_question_id, p_session_id;

  if r_mode is not null then
    -- Result must belong to the question's org (null-org demo questions
    -- may be answered from any org the player belongs to; the insert
    -- policies already bound that).
    if q_org is not null and r_org is distinct from q_org then
      r_mode := null;
    elsif p_session_id is not null then
      -- Live: host must have revealed this round first.
      if p_round_token is null or not exists (
           select 1 from public.live_room_events e
            where e.session_id = p_session_id
              and e.app = p_app
              and e.event_type = 'reveal'
              and e.round_token = p_round_token) then
        r_mode := null;
      end if;
    else
      -- Practice/learn: not while sitting in an open live room for the
      -- same org/app, so a practice result cannot unlock a live key.
      if exists (
           select 1
             from public.live_room_participants p
             join public.game_sessions gs on gs.id = p.session_id
            where p.user_id = v_uid
              and gs.status = 'open'
              and gs.app = p_app
              and gs.organization_id = r_org) then
        r_mode := null;
      end if;
    end if;
  end if;

  if r_mode is null and not v_staff then
    return null;
  end if;
  if r_mode is null then
    r_correct := null; r_points := null; r_time := null;
  end if;

  if p_app = 'qb' then
    v_key := jsonb_build_object(
      'targets', coalesce(
        public.pigskin_qb_key_targets(q_detail, q_title), '[]'::jsonb));
  elsif p_app = 'ol' then
    v_key := jsonb_build_object(
      'targets', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'x', (e->>'x')::numeric, 'y', (e->>'y')::numeric,
                 'radius', 0.065) order by ord)
          from (select e, ord
                  from (select value as e, ordinality as ord
                          from jsonb_array_elements(
                                 case when jsonb_typeof(q_detail->'targets')
                                      = 'array'
                                      then q_detail->'targets'
                                      else '[]'::jsonb end)
                               with ordinality) all_e
                 where jsonb_typeof(e->'x') = 'number'
                   and jsonb_typeof(e->'y') = 'number'
                   and (e->>'x')::numeric between 0 and 1
                   and (e->>'y')::numeric between 0 and 1
                 order by ord
                 limit 7) s), '[]'::jsonb),
      'correctAnswer', coalesce(nullif(q_correct_answer, ''),
                                q_detail->>'correctAnswer', ''));
  else
    v_key := jsonb_build_object(
      'defenderSpots', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'x', least(1, greatest(0, (e->>'x')::numeric)),
                 'y', least(1, greatest(0, (e->>'y')::numeric)))
               order by ord)
          from (select e, ord
                  from (select value as e, ordinality as ord
                          from jsonb_array_elements(
                                 case when jsonb_typeof(
                                        q_detail->'defenderSpots') = 'array'
                                      then q_detail->'defenderSpots'
                                      else '[]'::jsonb end)
                               with ordinality) all_e
                 where jsonb_typeof(e->'x') = 'number'
                   and jsonb_typeof(e->'y') = 'number'
                 order by ord
                 limit 11) s), '[]'::jsonb),
      'spotLabels', case
        when jsonb_typeof(q_detail->'spotLabels') = 'array'
        then q_detail->'spotLabels'
        when jsonb_typeof(q_detail->'defenderSpots') = 'array'
        then coalesce((
          select jsonb_agg(coalesce(e->>'label','') order by ord)
            from (select value as e, ordinality as ord
                    from jsonb_array_elements(q_detail->'defenderSpots')
                         with ordinality
                   order by ordinality
                   limit 11) s), '[]'::jsonb)
        else '[]'::jsonb end,
      -- Original frame refs, released only through this gate.
      'imageUrl', q_image_url,
      'imagePath', q_detail->>'imagePath',
      'wideImagePath', q_detail->>'wideImagePath',
      'erasedImagePath', q_detail->>'erasedImagePath');
  end if;

  return jsonb_build_object(
    'app', p_app,
    'question_id', p_question_id,
    'correct_count', r_correct,
    'points', r_points,
    'response_time', r_time,
    'mode', r_mode,
    'key', v_key);
end $$;

revoke all on function public.pigskin_reveal_answer(text, bigint, uuid, text)
  from public, anon;
grant execute on function public.pigskin_reveal_answer(text, bigint, uuid, text)
  to authenticated;

-- ---- live payload key guard ----------------------------------------------
-- Host events are readable by every session participant, including
-- players who have not locked, and rows persist. Key material must
-- never ride in them; players fetch the key through the reveal RPC
-- after locking and after the host reveal. spotLabels are allowed
-- (position labels only, needed for alignment prompts).
create or replace function public.answer_key_payload_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  k text;
begin
  foreach k in array array['targets','correctAnswer','defenderSpots',
                           'originalImage','meta'] loop
    if new.payload ? k
       or (jsonb_typeof(new.payload->'question') = 'object'
           and new.payload->'question' ? k) then
      raise exception 'host event payload must not carry answer key field %', k
        using errcode = '23514';
    end if;
  end loop;
  return new;
end $$;

revoke all on function public.answer_key_payload_guard()
  from public, anon;
grant execute on function public.answer_key_payload_guard()
  to authenticated;

drop trigger if exists answer_key_payload_guard
  on public.live_room_events;
create trigger answer_key_payload_guard
  before insert on public.live_room_events
  for each row execute function public.answer_key_payload_guard();

-- ---- live insert window + response_time floor ----------------------------
-- Trigger name sorts before qb/ol/def_results_server_scoring so the
-- floored response_time is what server scoring prices. Practice/learn
-- inserts pass through untouched.
create or replace function public.answer_key_live_window_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_app text;
  v_window numeric;
  v_start timestamptz;
  v_token text;
  v_elapsed numeric;
  v_floor numeric;
begin
  if new.mode <> 'live' then
    return new;
  end if;
  v_app := case TG_TABLE_NAME
             when 'qb_results' then 'qb'
             when 'ol_results' then 'ol'
             else 'def' end;
  v_window := case v_app when 'qb' then 7.5 when 'ol' then 10 else 20 end;

  select e.created_at, e.round_token into v_start, v_token
    from public.live_room_events e
   where e.session_id = new.session_id
     and e.app = v_app
     and e.event_type = 'start-snap'
     and e.payload->'question'->>'id' = new.question_id::text
   order by e.created_at desc
   limit 1;
  if v_start is null then
    raise exception 'live result has no released snap for this question'
      using errcode = '23514';
  end if;

  -- Answer window opens ~6.9s after the start row (900ms lead + 3s
  -- play call + 3s look) and runs v_window seconds; 15s grace covers
  -- save latency/retries on gym wifi.
  if now() > v_start + make_interval(secs => 6.9 + v_window + 15) then
    raise exception 'live result arrived after the snap window closed'
      using errcode = '23514';
  end if;
  if exists (
       select 1 from public.live_room_events e
        where e.session_id = new.session_id
          and e.app = v_app
          and e.event_type = 'reveal'
          and e.round_token = v_token
          and e.created_at < now() - interval '5 seconds') then
    raise exception 'live result arrived after the round was revealed'
      using errcode = '23514';
  end if;

  -- Server floor on claimed response_time: true elapsed since the
  -- answer window opened, minus a 2.0s allowance (lead variance,
  -- realtime latency, host/server clock skew, save latency). Honest
  -- claims sit above the floor and are untouched.
  v_elapsed := extract(epoch from (now() - v_start)) - 6.9;
  v_floor := least(v_window, greatest(0, v_elapsed - 2.0));
  if new.response_time is null or new.response_time < v_floor then
    new.response_time := v_floor;
  end if;
  return new;
end $$;

revoke all on function public.answer_key_live_window_guard()
  from public, anon;
grant execute on function public.answer_key_live_window_guard()
  to authenticated;

drop trigger if exists answer_key_live_window_guard on public.qb_results;
create trigger answer_key_live_window_guard
  before insert on public.qb_results
  for each row execute function public.answer_key_live_window_guard();
drop trigger if exists answer_key_live_window_guard on public.ol_results;
create trigger answer_key_live_window_guard
  before insert on public.ol_results
  for each row execute function public.answer_key_live_window_guard();
drop trigger if exists answer_key_live_window_guard on public.def_results;
create trigger answer_key_live_window_guard
  before insert on public.def_results
  for each row execute function public.answer_key_live_window_guard();

-- ---- base-table question reads: staff/admin only -------------------------
-- Players move to pigskin_player_questions (stripped) above. Staff of
-- the org keep full rows for Coach Setup; Pigskin admins keep all.
alter policy "Org members read QB questions" on public.qb_questions
  using (public.org_role_in(organization_id,
                            array['owner','admin','coach']));
alter policy pigskin_school_bank_read_v1 on public.qb_questions
  using (public.is_pigskin_admin()
         or public.org_role_in(organization_id,
                               array['owner','admin','coach']));

alter policy "Org members read OL questions" on public.ol_questions
  using (public.org_role_in(organization_id,
                            array['owner','admin','coach']));
alter policy pigskin_school_bank_read_v1 on public.ol_questions
  using (public.is_pigskin_admin()
         or public.org_role_in(organization_id,
                               array['owner','admin','coach']));

alter policy "Org members read DEF questions" on public.def_questions
  using (public.org_role_in(organization_id,
                            array['owner','admin','coach']));
alter policy pigskin_school_bank_read_v1 on public.def_questions
  using (public.is_pigskin_admin()
         or public.org_role_in(organization_id,
                               array['owner','admin','coach']));

-- ---- in-transaction verification ------------------------------------------
do $$
declare
  bad text;
  n bigint;
begin
  -- No permissive SELECT/ALL policy on the question tables may still
  -- grant through a player/member clause.
  select string_agg(pp.tablename || ' policy "' || pp.policyname || '"',
                    ', ' order by pp.tablename, pp.policyname)
    into bad
    from pg_policies pp
    join pg_policy pol on pol.polname = pp.policyname
     and pol.polrelid = ('public.' || pp.tablename)::regclass
   where pp.schemaname = 'public'
     and pp.tablename in ('qb_questions','ol_questions','def_questions')
     and pp.cmd in ('SELECT','ALL')
     and pol.polpermissive
     and (coalesce(pp.qual,'') ilike '%is_org_member%'
          or coalesce(pp.qual,'') ilike '%is_org_player%'
          or coalesce(pp.qual,'') ilike '%player_identities%');
  if bad is not null then
    raise exception
      'answer-key verification: player-read policies remain: %', bad;
  end if;

  select count(*) into n from pg_trigger
   where tgname in ('answer_key_payload_guard',
                    'answer_key_live_window_guard')
     and not tgisinternal;
  if n <> 4 then
    raise exception 'answer-key verification: expected 4 guard triggers, found %', n;
  end if;

  select count(*) into n from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.proname in ('pigskin_player_questions','pigskin_reveal_answer')
     and p.prosecdef;
  if n <> 2 then
    raise exception 'answer-key verification: expected 2 security-definer RPCs, found %', n;
  end if;

  if not has_function_privilege('authenticated',
        'public.pigskin_player_questions(text,uuid)', 'execute')
     or not has_function_privilege('authenticated',
        'public.pigskin_reveal_answer(text,bigint,uuid,text)', 'execute') then
    raise exception 'answer-key verification: RPC execute grants missing';
  end if;
  if has_function_privilege('anon',
        'public.pigskin_player_questions(text,uuid)', 'execute')
     or has_function_privilege('anon',
        'public.pigskin_reveal_answer(text,bigint,uuid,text)', 'execute')
     or has_function_privilege('authenticated',
        'public.pigskin_qb_key_targets(jsonb,text)', 'execute') then
    raise exception 'answer-key verification: key helper/RPC exposed too widely';
  end if;
end $$;

commit;
