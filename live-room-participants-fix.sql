-- Live-room presence bound to the authenticated user (Dec 29, 2026).
-- NOT APPLIED. Rides Tommy's pending exact override with
-- admin-practice-not-saved.patch, results-org-binding-fix.sql and
-- results-points-time-fix.sql. Apply this SQL BEFORE the client patch
-- (live-room-participants.patch): the patched join flow upserts a
-- participant row and fails closed if the table is missing.
--
-- Problem: host presence came from Supabase Realtime presence payloads,
-- which are self-asserted. The Dec 28 roster filter stopped fake
-- non-roster tiles, but any signed-in teammate could track presence as
-- another roster player (profileId = that player's user_id), creating
-- their tile and blocking auto-reveal until the round timer/manual
-- reveal, because the spoofed "online" player never locks an answer.
-- player-ready broadcasts had the same self-asserted profileId.
--
-- Fix: presence moves to public.live_room_participants. RLS forces
-- user_id = auth.uid() for ordinary players, so a participant row can
-- only ever name the signed-in user. Pigskin admins keep the existing
-- demo exception (admin access joins under a player profile, matching
-- the results insert policy "Admin may save under any player").
-- The row must also match an open live game_sessions row for the same
-- organization and app, and ordinary players must pass is_org_player
-- (enabled, not must-change, app ready) for that app.
--
-- Residuals this does NOT close: broadcast events on the public
-- realtime channel are still self-asserted, so a teammate who knows
-- the topic could send a fake start-snap/reveal/game-over broadcast
-- (host identity is not signed), and anyone who learns org+session+
-- code can listen. Closing that needs private channels with
-- realtime.messages RLS plus host-event authorization, or a
-- DB-driven room state machine. Presence/tiles/auto-reveal no longer
-- trust broadcasts after this set.

begin;

create table if not exists public.live_room_participants (
  session_id uuid not null references public.game_sessions (id) on delete cascade,
  organization_id uuid not null,
  app text not null check (app in ('qb', 'ol', 'def')),
  user_id uuid not null,
  joined_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  primary key (session_id, user_id)
);

create index if not exists live_room_participants_session_idx
  on public.live_room_participants (session_id);

alter table public.live_room_participants enable row level security;
-- Full replica identity so DELETE realtime events carry session_id and
-- the host's session-filtered subscription receives them.
alter table public.live_room_participants replica identity full;

revoke all on public.live_room_participants from public, anon;
grant select, insert, update, delete
  on public.live_room_participants to authenticated;

drop policy if exists "Live participants read own or staff" on public.live_room_participants;
create policy "Live participants read own or staff"
on public.live_room_participants
for select
to authenticated
using (
  user_id = auth.uid()
  or public.is_pigskin_admin()
  or public.org_role_in(organization_id, array['owner', 'admin', 'coach'])
);

drop policy if exists "Live participants join as self" on public.live_room_participants;
create policy "Live participants join as self"
on public.live_room_participants
for insert
to authenticated
with check (
  exists (
    select 1
    from public.game_sessions gs
    where gs.id = session_id
      and gs.organization_id = organization_id
      and gs.app = app
      and gs.mode = 'live'
      and gs.status = 'open'
  )
  and (
    public.is_pigskin_admin()
    or (
      user_id = auth.uid()
      and public.is_org_player(organization_id, app)
    )
  )
);

drop policy if exists "Live participants heartbeat own" on public.live_room_participants;
create policy "Live participants heartbeat own"
on public.live_room_participants
for update
to authenticated
using (user_id = auth.uid() or public.is_pigskin_admin())
with check (
  exists (
    select 1
    from public.game_sessions gs
    where gs.id = session_id
      and gs.organization_id = organization_id
      and gs.app = app
      and gs.mode = 'live'
      and gs.status = 'open'
  )
  and (
    public.is_pigskin_admin()
    or (
      user_id = auth.uid()
      and public.is_org_player(organization_id, app)
    )
  )
);

drop policy if exists "Live participants leave own or staff" on public.live_room_participants;
create policy "Live participants leave own or staff"
on public.live_room_participants
for delete
to authenticated
using (
  user_id = auth.uid()
  or public.is_pigskin_admin()
  or public.org_role_in(organization_id, array['owner', 'admin', 'coach'])
);

-- Host listens for participant joins/heartbeats/leaves.
do $$
begin
  if not exists (
    select 1
    from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'live_room_participants'
  ) then
    alter publication supabase_realtime add table public.live_room_participants;
  end if;
end $$;

-- In-transaction verification: table, RLS, 4 policies, no anon grant,
-- realtime publication membership. Abort (never force) on any miss.
do $$
declare
  v_policies int;
  v_anon boolean;
  v_rls boolean;
  v_pub boolean;
begin
  select count(*) into v_policies
  from pg_policies
  where schemaname = 'public'
    and tablename = 'live_room_participants';

  select relrowsecurity into v_rls
  from pg_class
  where oid = 'public.live_room_participants'::regclass;

  select has_table_privilege('anon', 'public.live_room_participants', 'select')
    into v_anon;

  select exists (
    select 1
    from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'live_room_participants'
  ) into v_pub;

  if v_policies <> 4 or not v_rls or v_anon or not v_pub then
    raise exception 'live_room_participants verification failed: policies=% rls=% anon_select=% realtime=%',
      v_policies, v_rls, v_anon, v_pub;
  end if;
end $$;

commit;
