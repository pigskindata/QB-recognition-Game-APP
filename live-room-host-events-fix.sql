-- Live-room host events bound to the session host (Dec 29, 2026).
-- NOT APPLIED. Rides Tommy's pending exact override with
-- admin-practice-not-saved.patch, results-org-binding-fix.sql,
-- results-points-time-fix.sql and the live-room-participants set.
-- Apply order: live-room-participants-fix.sql FIRST (the read policy
-- below references public.live_room_participants and this script
-- aborts without it), then this SQL, then the client patches
-- (live-room-participants.patch + live-room-host-events.patch).
-- Host sends fail closed without this table.
--
-- Problem: start-snap / reveal / game-over were Supabase Realtime
-- broadcasts on a public channel whose topic is derivable from
-- org + session + room code. Broadcast payloads are self-asserted,
-- so any signed-in teammate (or anyone who learned the topic) could
-- fake a host event: start a snap with attacker-chosen question and
-- targets, reveal early with a forged scoreboard, or end the game.
-- Players checked only room/organizationId/sessionId strings inside
-- the payload, which the sender also controls. The 'answer'
-- broadcast helper was dead code (defined, never called, no
-- listener); the client patch neutralizes it.
--
-- Fix: host events become rows in public.live_room_events.
--   * Insert: RLS requires host_user_id = auth.uid() plus same-org
--     staff (owner/admin/coach) or Pigskin admin; a security-definer
--     trigger then narrows that to the actual game_sessions host
--     (or Pigskin admin, for admin-demo rooms), and binds session,
--     organization, app, room code and payload shape. A same-org
--     coach who did not host the session cannot send its events.
--   * Read: only the host, same-org staff, Pigskin admin, or a
--     player with a live_room_participants row for that session
--     (user_id = auth.uid(), which participants RLS forces to the
--     signed-in user). No anon access at all.
--   * Immutable: authenticated gets SELECT + INSERT only, no
--     UPDATE/DELETE. Unique indexes make host retries idempotent
--     (one start-snap and one reveal per round, one game-over per
--     session); the client treats a unique-violation as "already
--     landed".
--   * Players subscribe via postgres_changes INSERT (RLS-gated,
--     like qb_results / live_room_participants already do) plus an
--     initial SELECT for late join / reconnect. The host never
--     subscribes, preserving broadcast self:false.
--
-- Residuals this does NOT close:
--   * The public channel still carries presence + player-ready
--     (profileId/name visible to anyone who learns the topic).
--     After the participants patch the host trusts neither for
--     tiles/auto-reveal; player-ready only triggers a DB reload.
--   * Start-snap payloads still carry the answer material players
--     score against (QB targets, OL correctAnswer/targets,
--     Defensive defenderSpots), now readable by session
--     participants from the row as well as from the event. That is
--     the existing client-scoring design; server-side scoring from
--     picks is the full fix.
--   * The host is trusted for event content (question choice,
--     targets, scoreboard) within the validated shape; the
--     scoreboard is host-computed, results rows remain the record.
--   * Event rows persist until the session row is deleted
--     (cascade). No client DELETE grant; purge old sessions
--     server-side if retention ever matters.
--   * A participant row left behind by a closed tab still reads
--     that session's events until cleanup; same-school, own-room
--     scope only.

begin;

-- Fail-closed prechecks: dependencies must already exist with the
-- expected shape. Diagnose drift, never force.
do $$
declare
  v_missing text;
begin
  if to_regclass('public.game_sessions') is null then
    raise exception 'public.game_sessions missing; aborting';
  end if;
  if to_regclass('public.live_room_participants') is null then
    raise exception 'public.live_room_participants missing; apply live-room-participants-fix.sql first';
  end if;

  select string_agg(c, ', ') into v_missing
  from unnest(array['id','organization_id','app','mode','room_code','host_user_id','status']) as c
  where not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'game_sessions'
      and column_name = c
  );
  if v_missing is not null then
    raise exception 'game_sessions missing columns: %', v_missing;
  end if;

  select string_agg(c, ', ') into v_missing
  from unnest(array['session_id','user_id']) as c
  where not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'live_room_participants'
      and column_name = c
  );
  if v_missing is not null then
    raise exception 'live_room_participants missing columns: %', v_missing;
  end if;

  if not exists (select 1 from pg_proc
                 where pronamespace = 'public'::regnamespace
                   and proname = 'is_pigskin_admin') then
    raise exception 'public.is_pigskin_admin missing; aborting';
  end if;
  if not exists (select 1 from pg_proc
                 where pronamespace = 'public'::regnamespace
                   and proname = 'org_role_in') then
    raise exception 'public.org_role_in missing; aborting';
  end if;
end $$;

create table if not exists public.live_room_events (
  id uuid primary key default gen_random_uuid(),
  session_id uuid not null references public.game_sessions (id) on delete cascade,
  organization_id uuid not null,
  app text not null constraint live_room_events_app_check
    check (app in ('qb', 'ol', 'def')),
  event_type text not null constraint live_room_events_event_check
    check (event_type in ('start-snap', 'reveal', 'game-over')),
  round_token text,
  round_index integer,
  host_user_id uuid not null,
  payload jsonb not null constraint live_room_events_payload_check
    check (jsonb_typeof(payload) = 'object'
           and octet_length(payload::text) <= 65536),
  created_at timestamptz not null default now(),
  constraint live_room_events_round_check check (
    (event_type = 'game-over' and round_token is null and round_index is null)
    or (event_type in ('start-snap', 'reveal')
        and round_token is not null
        and length(round_token) between 1 and 128
        and round_index is not null and round_index >= 0)
  )
);

-- One start-snap and one reveal per round, one game-over per
-- session: host retries (and End Game after Finish Game) collide
-- here and the client treats 23505 as already-sent.
create unique index if not exists live_room_events_round_token_uidx
  on public.live_room_events (session_id, event_type, round_token)
  where round_token is not null;
create unique index if not exists live_room_events_round_index_uidx
  on public.live_room_events (session_id, event_type, round_index)
  where round_index is not null;
create unique index if not exists live_room_events_game_over_uidx
  on public.live_room_events (session_id)
  where event_type = 'game-over';
create index if not exists live_room_events_session_created_idx
  on public.live_room_events (session_id, created_at);

alter table public.live_room_events enable row level security;
-- Default replica identity is enough: players subscribe to INSERT
-- only, and the new row is delivered whole. No UPDATE/DELETE
-- events are consumed.
alter table public.live_room_events replica identity default;

revoke all on public.live_room_events from public, anon;
revoke update, delete on public.live_room_events from authenticated;
grant select, insert on public.live_room_events to authenticated;

drop policy if exists "Live host events read participants or staff" on public.live_room_events;
create policy "Live host events read participants or staff"
on public.live_room_events
for select
to authenticated
using (
  host_user_id = auth.uid()
  or public.is_pigskin_admin()
  or public.org_role_in(organization_id, array['owner', 'admin', 'coach'])
  or exists (
    select 1
    from public.live_room_participants p
    where p.session_id = live_room_events.session_id
      and p.user_id = auth.uid()
  )
);

-- RLS layer: sender names themself and is same-org staff or Pigskin
-- admin. The trigger below narrows staff to the session's host.
drop policy if exists "Live host events insert by staff or admin" on public.live_room_events;
create policy "Live host events insert by staff or admin"
on public.live_room_events
for insert
to authenticated
with check (
  host_user_id = auth.uid()
  and (
    public.is_pigskin_admin()
    or public.org_role_in(organization_id, array['owner', 'admin', 'coach'])
  )
);

-- Authoritative binding, security definer so the session lookup is
-- not filtered by the caller's RLS view; returns only pass/reject.
create or replace function public.live_room_events_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_session record;
  v_board_bad boolean;
begin
  if auth.uid() is null or new.host_user_id <> auth.uid() then
    raise exception 'host event sender must be the signed-in host'
      using errcode = '42501';
  end if;

  select organization_id, app, mode, room_code, host_user_id, status
    into v_session
    from public.game_sessions
   where id = new.session_id;
  if not found then
    raise exception 'host event session does not exist'
      using errcode = '23503';
  end if;
  if v_session.organization_id <> new.organization_id
     or v_session.app <> new.app
     or v_session.mode <> 'live' then
    raise exception 'host event does not match session organization/app/mode'
      using errcode = '23514';
  end if;
  if not (public.is_pigskin_admin() or v_session.host_user_id = auth.uid()) then
    raise exception 'only the session host may send host events'
      using errcode = '42501';
  end if;
  -- Start/reveal only while the room is open. Game-over may also
  -- land just after close so End Game ordering cannot strand it.
  if new.event_type in ('start-snap', 'reveal') and v_session.status <> 'open' then
    raise exception 'host event session is not open'
      using errcode = '23514';
  end if;
  if new.event_type = 'game-over' and v_session.status not in ('open', 'closed') then
    raise exception 'host event session is not open or closed'
      using errcode = '23514';
  end if;

  -- Payload identity fields must match the row/session, so what
  -- players validate client-side is what was authorized here.
  if new.payload ->> 'room' is distinct from v_session.room_code
     or (new.payload ->> 'organizationId')::uuid is distinct from new.organization_id
     or (new.payload ->> 'sessionId')::uuid is distinct from new.session_id then
    raise exception 'host event payload identity does not match session'
      using errcode = '23514';
  end if;

  if new.event_type in ('start-snap', 'reveal') then
    if new.payload ->> 'roundToken' is distinct from new.round_token
       or coalesce(new.payload ->> 'index', '') !~ '^[0-9]+$'
       or (new.payload ->> 'index')::integer <> new.round_index then
      raise exception 'host event payload round does not match row'
        using errcode = '23514';
    end if;
  end if;

  if new.event_type = 'start-snap' then
    if jsonb_typeof(new.payload -> 'question') <> 'object'
       or coalesce(new.payload -> 'question' ->> 'id', '') = ''
       or jsonb_typeof(new.payload -> 'startsAt') <> 'number'
       or jsonb_typeof(new.payload -> 'endsAt') <> 'number'
       or (new.payload ->> 'endsAt')::numeric
            - (new.payload ->> 'startsAt')::numeric not between 1000 and 300000 then
      raise exception 'start-snap payload missing question or sane timing'
        using errcode = '23514';
    end if;
  end if;

  if new.event_type in ('reveal', 'game-over') then
    if jsonb_typeof(new.payload -> 'scoreboard') <> 'array'
       or jsonb_array_length(new.payload -> 'scoreboard') > 500 then
      raise exception 'host event scoreboard must be an array of at most 500'
        using errcode = '23514';
    end if;
    -- Scoreboard names/scores render in player HTML; pin the shape.
    select exists (
      select 1
      from jsonb_array_elements(new.payload -> 'scoreboard') as e
      where jsonb_typeof(e) <> 'object'
         or jsonb_typeof(e -> 'name') <> 'string'
         or length(e ->> 'name') > 200
         or jsonb_typeof(e -> 'score') <> 'number'
    ) into v_board_bad;
    if v_board_bad then
      raise exception 'host event scoreboard entry shape invalid'
        using errcode = '23514';
    end if;
  end if;

  return new;
end $$;

-- Direct calls to a trigger function error out; authenticated keeps
-- EXECUTE so trigger invocation can never be privilege-blocked.
revoke all on function public.live_room_events_guard() from public, anon;
grant execute on function public.live_room_events_guard() to authenticated;

drop trigger if exists live_room_events_guard on public.live_room_events;
create trigger live_room_events_guard
  before insert on public.live_room_events
  for each row execute function public.live_room_events_guard();

-- Players listen for host events.
do $$
begin
  if not exists (
    select 1
    from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'live_room_events'
  ) then
    alter publication supabase_realtime add table public.live_room_events;
  end if;
end $$;

-- In-transaction verification: constraints, RLS, 2 policies, grants,
-- trigger, unique indexes, realtime publication. Abort on any miss.
do $$
declare
  v_policies int;
  v_constraints int;
  v_indexes int;
  v_triggers int;
  v_rls boolean;
  v_anon_select boolean;
  v_anon_insert boolean;
  v_auth_update boolean;
  v_auth_delete boolean;
  v_pub boolean;
begin
  select count(*) into v_policies
  from pg_policies
  where schemaname = 'public' and tablename = 'live_room_events';

  select count(*) into v_constraints
  from pg_constraint
  where conrelid = 'public.live_room_events'::regclass
    and conname in ('live_room_events_app_check',
                    'live_room_events_event_check',
                    'live_room_events_payload_check',
                    'live_room_events_round_check');

  select count(*) into v_indexes
  from pg_indexes
  where schemaname = 'public' and tablename = 'live_room_events'
    and indexname in ('live_room_events_round_token_uidx',
                      'live_room_events_round_index_uidx',
                      'live_room_events_game_over_uidx',
                      'live_room_events_session_created_idx');

  select count(*) into v_triggers
  from pg_trigger
  where tgrelid = 'public.live_room_events'::regclass
    and tgname = 'live_room_events_guard' and not tgisinternal;

  select relrowsecurity into v_rls
  from pg_class
  where oid = 'public.live_room_events'::regclass;

  select has_table_privilege('anon', 'public.live_room_events', 'select'),
         has_table_privilege('anon', 'public.live_room_events', 'insert'),
         has_table_privilege('authenticated', 'public.live_room_events', 'update'),
         has_table_privilege('authenticated', 'public.live_room_events', 'delete')
    into v_anon_select, v_anon_insert, v_auth_update, v_auth_delete;

  select exists (
    select 1
    from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'live_room_events'
  ) into v_pub;

  if v_policies <> 2 or v_constraints <> 4 or v_indexes <> 4
     or v_triggers <> 1 or not v_rls
     or v_anon_select or v_anon_insert
     or v_auth_update or v_auth_delete or not v_pub then
    raise exception 'live_room_events verification failed: policies=% constraints=% indexes=% triggers=% rls=% anon_select=% anon_insert=% auth_update=% auth_delete=% realtime=%',
      v_policies, v_constraints, v_indexes, v_triggers, v_rls,
      v_anon_select, v_anon_insert, v_auth_update, v_auth_delete, v_pub;
  end if;
end $$;

commit;

-- After applying (with the client patch), live reps: host releases
-- a snap and the joined player gets it; reveal and game-over land;
-- a fake broadcast start-snap/reveal/game-over on the channel is
-- ignored; a player insert into live_room_events is rejected; a
-- same-org non-host coach insert is rejected; a South player
-- cannot read North events; late join mid-snap lands in the snap,
-- late join after reveal sees the board, after game-over sees the
-- final; End Game after Finish Game does not error.
