-- Defensive original-frame storage reads -- Dec 29, 2026 8:06 AM EST loop run
-- NOT applied. Blocker: Tommy exact repo/build override (rides the same
-- approval as admin-practice-not-saved + results-org-binding +
-- results-points-time + live-room-participants + live-room-host-events +
-- server-scoring + answer-key-withholding). Run as founder in Supabase
-- pigskin-varsity (oexwdevhpxakuahzadsl) SQL Editor. Fail-closed: any
-- precheck violation aborts the whole transaction, nothing changes.
--
-- Deploy order: participants SQL, host-events SQL, org-binding/points-time
-- SQL (any order), server-scoring SQL, answer-key-withholding SQL, then
-- the client patches together per repo in one window (no live room),
-- live-byte verify, THEN this SQL. It must not run before the answer-key
-- client is live: the old client signs the original frame for every
-- question at bank load, and this policy would deny those signings
-- (erased-frame play would still work, the reveal frame would not).
-- Prechecks below enforce the answer-key SQL half (pigskin_reveal_answer
-- + pigskin_detail_obj must exist); the client-live half is a manual
-- step for whoever applies this.
--
-- Problem (residual named in answer-key-withholding-fix.sql): that set
-- withholds the Defensive original-frame path from players, but paths
-- already delivered to current players stay fetchable. Naming audit
-- (Defensive index.html saveQuestion, c7489d3): every frame lives in the
-- private def-id-images bucket under
--   <org>/questions/<year>/<epoch-ms>-<uuid>[-wide|-erased]-<safe-name>
-- The original carries NO marker; erased/wide carry -erased-/-wide-
-- before the coach's file name. A filename-marker policy is therefore
-- NOT safe: an original uploaded from a file named e.g.
-- "erased-frame.jpg" produces "...-<uuid>-erased-frame.jpg" and would
-- pass a marker check, and a marker check would also break the reveal
-- (the original must become readable after the player answers). This
-- set keys on question references instead of names.
--
-- Who can read the original today: buckets are private and every
-- storage.objects policy is authenticated-only (live read Dec 27, 2026,
-- recorded in granted-app-storage-rls-fix.sql), so signed-out and
-- cross-school reads already fail. But the RESTRICTIVE
-- pigskin_school_media_read_v1 policy (granted-app + ready amendment,
-- applied Dec 28, 2026) passes any object under the player's own org
-- prefix for a granted, enabled, not-must-change Defensive player on a
-- ready app row, and its replicated-question branch passes the original
-- via detail.imagePath/image_url. So an ordinary same-school Defensive
-- player who saved (or is handed) an original-frame path can sign and
-- read the un-erased frame -- defenders back in their spots -- before
-- answering, even after answer-key withholding ships. Paths carry a
-- UUID, so this needs a delivered/leaked path, not guessing; every
-- current player was delivered all of them by the pre-withholding
-- client (hydrateQuestionImages signed imagePath for the whole bank).
--
-- QB/OL checked, no equivalent hole: their question image IS the
-- stimulus players are meant to see (same naming shape, -wide- second
-- angle also player-visible by design in all three apps), and no
-- QB/OL frame is withheld. This set touches def-id-images only.
--
-- Fix, two parts, no client change:
-- 1. public.pigskin_def_player_image_readable(p_name): classification +
--    reveal gate for one def-id-images object, mirroring
--    pigskin_reveal_answer. True when the object is referenced as a
--    question's erased or wide frame (player-visible by design), or is
--    referenced as the original frame (detail.imagePath or image_url)
--    AND the caller holds a qualifying own result for that question:
--    practice/learn within 20 minutes while not sitting in an open live
--    Defensive room for that org, or a live result whose session's host
--    reveal event landed at/after the lock (10s slack for the
--    result-after-reveal insert window) with the result itself inside
--    20 minutes. The 20-minute bound on live matters: storage reads
--    carry no session context, so an unbounded live unlock would make
--    the original readable forever after the first reveal, including
--    before a later room reusing the question. The reveal screen signs
--    the original seconds after the gate opens, well inside the bound.
--    This helper only classifies; the policy still requires the
--    granted/enabled/ready player identity (or staff/admin) exactly as
--    today, so cross-school, ungranted-app, paused-app, disabled and
--    must-change reads keep failing where they fail now.
-- 2. pigskin_school_media_read_v1 is re-issued with its current
--    expression plus two narrowings, both def-only: the own-org player
--    clause additionally requires the helper for def-id-images, and the
--    replicated def-question branch requires the helper for granted
--    players (staff of the question's org keep full replicated access,
--    so coach authoring/editing and the coach library are unchanged;
--    Pigskin admin and branding clauses untouched; qb/ol branches
--    byte-for-byte the current expression).
--
-- Already-delivered paths: no rename/rotation needed. The policy check
-- is by reference + result gate, so a saved original path stops working
-- the moment this applies, for every existing question, without moving
-- objects or rewriting detail. Signed URLs already issued are bearer
-- URLs until they expire (client signs for 3600s), so an original signed
-- in the hour before this applies stays readable for at most that hour;
-- that is the same exposure every signed image already has and it
-- cannot be recalled by policy.
--
-- Honest residuals:
-- * Sacrifice-a-rep (already named in answer-key withholding): a saved
--   practice/learn result opens the original for 20 minutes, same as
--   the reveal RPC. Closing it needs the product rule, not storage.
-- * Same frame reused as two questions (e.g. Place the Front + Place
--   the Secondary on one still): answering one opens the original,
--   which shows the other unit too. The reveal RPC has the same shape.
-- * Wide angle stays player-visible by design; an unerased wide upload
--   shows defenders (coach's call, already documented).
-- * A path referenced as BOTH an original and an erased/wide frame
--   would classify as player-visible, so the precheck aborts on any
--   such collision instead of guessing; the coach re-uploads one frame
--   and this is re-run.
-- * Unreferenced def objects (orphans from failed saves) become
--   staff/admin-only for players. Nothing player-facing references
--   them; coach cleanup paths are staff reads and keep working.
--
-- Pre-apply verification queries (read-only; run first, stop and report
-- on surprises instead of forcing):
--   select policyname, permissive, cmd, roles, qual from pg_policies
--    where schemaname='storage' and tablename='objects'
--    order by policyname;
--   -- expect pigskin_school_media_read_v1 RESTRICTIVE SELECT with
--   -- player_identities + pigskin_team_v1 ready clauses (granted-app
--   -- storage fix applied); every other SELECT/ALL policy permissive
--   -- (a restrictive policy ANDs over permissive passes, so permissive
--   -- passes cannot bypass this set; any OTHER restrictive policy must
--   -- be understood before applying).
--   select count(*) from public.def_questions q
--    where exists (select 1 from public.def_questions o
--      where public.pigskin_detail_obj(o.detail)->>'imagePath'
--              in (public.pigskin_detail_obj(q.detail)->>'erasedImagePath',
--                  public.pigskin_detail_obj(q.detail)->>'wideImagePath')
--         or o.image_url
--              in (public.pigskin_detail_obj(q.detail)->>'erasedImagePath',
--                  public.pigskin_detail_obj(q.detail)->>'wideImagePath'));
--   -- expect 0 (original/erased path collisions; precheck enforces).
--
-- After-apply reps: ordinary North Defensive player loads the bank,
-- erased + wide frames sign and play, timed + Learn reps save and the
-- reveal shows the original frame (defenders back) with the
-- erased/original toggle working; direct storage sign of a saved North
-- original path BEFORE answering is denied, and denied again 20+
-- minutes after a practice result; North live room: original sign
-- denied before host reveal, allowed at reveal; South player cannot
-- sign North erased/wide/original; QB-only player cannot sign North
-- Defensive erased; coach opens Coach Setup, original + erased load,
-- edits and saves a play, new erased frame plays for the player;
-- admin demo practice reveal still shows the original; North/South
-- branding unchanged; signed-out signs nothing.

begin;

-- Prechecks: dependencies, current policy shape, path collisions.
do $$
declare
  missing text;
  v_qual text;
  v_collisions bigint;
begin
  select string_agg(req, ', ' order by req) into missing
    from unnest(array[
      'pigskin_is_admin()','org_role_in()','is_org_member()',
      'pigskin_can_read_org()','pigskin_detail_obj()',
      'pigskin_reveal_answer()'
    ]) as req
   where not exists (
     select 1 from pg_proc p
      where p.pronamespace = 'public'::regnamespace
        and p.proname = split_part(req, '(', 1));
  if missing is not null then
    raise exception
      'def-original-storage precheck missing functions (deploy answer-key SQL first): %',
      missing;
  end if;

  select string_agg(req, ', ' order by req) into missing
    from unnest(array[
      'live_room_participants','live_room_events','def_questions',
      'def_results','player_identities'
    ]) as req
   where not exists (
     select 1 from information_schema.tables t
      where t.table_schema = 'public' and t.table_name = req);
  if missing is not null then
    raise exception
      'def-original-storage precheck missing tables (deploy participants/host-events SQL first): %',
      missing;
  end if;

  select qual into v_qual
    from pg_policies
   where schemaname = 'storage' and tablename = 'objects'
     and policyname = 'pigskin_school_media_read_v1'
     and cmd = 'SELECT' and permissive = 'RESTRICTIVE';
  if v_qual is null then
    raise exception
      'def-original-storage precheck: restrictive SELECT policy pigskin_school_media_read_v1 not found -- live policy read needed, do not force';
  end if;
  if position('player_identities' in v_qual) = 0
     or position('pigskin_team_v1' in v_qual) = 0
     or position('ready' in v_qual) = 0
     or position('def-id-images' in v_qual) = 0 then
    raise exception
      'def-original-storage precheck: live policy lacks granted-app/ready clauses -- apply granted-app-storage-rls-fix.sql first or re-read live policy, do not force';
  end if;
  if position('pigskin_def_player_image_readable' in v_qual) > 0 then
    raise exception
      'def-original-storage precheck: helper already in live policy -- set already applied, stop';
  end if;

  -- A path that is one question's original and another's (or its own)
  -- erased/wide frame would classify player-visible. Abort; the coach
  -- re-uploads one of the frames so the paths separate.
  select count(*) into v_collisions
    from public.def_questions q
   where exists (
     select 1 from public.def_questions o
      where public.pigskin_detail_obj(o.detail)->>'imagePath'
              in (public.pigskin_detail_obj(q.detail)->>'erasedImagePath',
                  public.pigskin_detail_obj(q.detail)->>'wideImagePath')
         or o.image_url
              in (public.pigskin_detail_obj(q.detail)->>'erasedImagePath',
                  public.pigskin_detail_obj(q.detail)->>'wideImagePath'));
  if v_collisions > 0 then
    raise exception
      'def-original-storage precheck: % question(s) share a path between original and erased/wide frames -- coach must re-upload one frame per collision, then re-run',
      v_collisions;
  end if;
end $$;

-- ---- classification + reveal-gate helper --------------------------------
-- Security definer so policy evaluation does not depend on the caller's
-- RLS view of def_questions/def_results (players hold no base-table
-- question SELECT after answer-key withholding). Returns classification
-- only; org/grant authorization stays in the policy expression.
create or replace function public.pigskin_def_player_image_readable(
  p_name text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null
     and p_name is not null
     and (
       -- Erased / wide frame: player-visible by design.
       exists (
         select 1 from public.def_questions q
          where p_name in (
                  public.pigskin_detail_obj(q.detail)->>'erasedImagePath',
                  public.pigskin_detail_obj(q.detail)->>'wideImagePath'))
       -- Original frame: only through the reveal gate, mirroring
       -- pigskin_reveal_answer (practice/learn 20 minutes, not in an
       -- open live room; live only after the host reveal, bounded to
       -- 20 minutes because storage reads carry no session context).
       or exists (
         select 1
           from public.def_questions q
           join public.def_results r on r.question_id = q.id
          where p_name in (
                  public.pigskin_detail_obj(q.detail)->>'imagePath',
                  q.image_url)
            and r.player_user_id = auth.uid()
            and (q.organization_id is null
                 or r.organization_id = q.organization_id)
            and r.played_at >= now() - interval '20 minutes'
            and r.played_at <= now() + interval '1 minute'
            and (
              (r.mode in ('practice', 'learn')
               and not exists (
                 select 1
                   from public.live_room_participants p
                   join public.game_sessions gs on gs.id = p.session_id
                  where p.user_id = auth.uid()
                    and gs.status = 'open'
                    and gs.app = 'def'
                    and gs.organization_id = r.organization_id))
              or (r.mode = 'live'
                  and r.session_id is not null
                  and exists (
                    select 1 from public.live_room_events e
                     where e.session_id = r.session_id
                       and e.app = 'def'
                       and e.event_type = 'reveal'
                       and e.created_at >= r.played_at - interval '10 seconds'
                       and e.created_at <= now() + interval '1 minute'))
            ))
     )
$$;

revoke all on function public.pigskin_def_player_image_readable(text)
  from public, anon;
grant execute on function public.pigskin_def_player_image_readable(text)
  to authenticated;

-- Helper lookups run per storage read; keep them indexed. Expression
-- must match the helper exactly (pigskin_detail_obj is immutable).
create index if not exists def_questions_erased_path_idx
  on public.def_questions
  ((public.pigskin_detail_obj(detail)->>'erasedImagePath'));
create index if not exists def_questions_wide_path_idx
  on public.def_questions
  ((public.pigskin_detail_obj(detail)->>'wideImagePath'));
create index if not exists def_questions_image_path_idx
  on public.def_questions
  ((public.pigskin_detail_obj(detail)->>'imagePath'));
create index if not exists def_results_player_question_idx
  on public.def_results (player_user_id, question_id, played_at desc);

-- ---- restrictive policy: current expression + def narrowings ------------
-- Base expression is granted-app-storage-rls-fix.sql as applied Dec 28,
-- 2026 (with the ready amendment). Only the two def narrowings marked
-- below differ; precheck above verified the live policy carries the
-- granted-app/ready shape before this replaces it.
alter policy pigskin_school_media_read_v1 on storage.objects
  using (
    bucket_id <> all (array['qb-id-images','ol-id-images','def-id-images'])
    or public.pigskin_is_admin()
    or (
      split_part(name, '/', 1) ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
      and (
        -- branding/logo carry: any member of that school
        (
          split_part(name, '/', 2) = 'branding'
          and public.is_org_member((split_part(name, '/', 1))::uuid)
        )
        -- app content: staff of that school, or granted player for this app
        or public.org_role_in(
             (split_part(name, '/', 1))::uuid,
             array['owner','admin','coach']
           )
        or exists (
          select 1 from public.player_identities pi
          where pi.organization_id = (split_part(name, '/', 1))::uuid
            and pi.user_id = auth.uid()
            and pi.app = case bucket_id
                           when 'qb-id-images' then 'qb'
                           when 'ol-id-images' then 'ol'
                           when 'def-id-images' then 'def'
                         end
            and pi.enabled
            and not pi.must_change_password
            and exists (select 1 from pigskin_team_v1.apps a
                        where a.team = pi.organization_id and a.app = pi.app and a.ready)
        )
      )
      -- NEW (def only): the conjunction below narrows the player
      -- clause above for def-id-images -- erased/wide frames pass,
      -- the original only through the reveal gate. Branding and staff
      -- pass it directly; qb/ol buckets pass it unconditionally.
      and (
        bucket_id <> 'def-id-images'
        or split_part(name, '/', 2) = 'branding'
        or public.org_role_in(
             (split_part(name, '/', 1))::uuid,
             array['owner','admin','coach']
           )
        or public.pigskin_def_player_image_readable(name)
      )
    )
    or (
      bucket_id = 'qb-id-images'
      and exists (
        select 1 from public.qb_questions q
        where ((q.detail ->> 'imagePath') = objects.name or q.image_url = objects.name)
          and public.pigskin_can_read_org(q.organization_id)
          and (
            public.org_role_in(q.organization_id, array['owner','admin','coach'])
            or exists (
              select 1 from public.player_identities pi
              where pi.organization_id = q.organization_id
                and pi.user_id = auth.uid() and pi.app = 'qb'
                and pi.enabled and not pi.must_change_password
                and exists (select 1 from pigskin_team_v1.apps a
                            where a.team = pi.organization_id and a.app = pi.app and a.ready)
            )
          )
      )
    )
    or (
      bucket_id = 'ol-id-images'
      and exists (
        select 1 from public.ol_questions q
        where ((q.detail ->> 'imagePath') = objects.name or q.image_url = objects.name)
          and public.pigskin_can_read_org(q.organization_id)
          and (
            public.org_role_in(q.organization_id, array['owner','admin','coach'])
            or exists (
              select 1 from public.player_identities pi
              where pi.organization_id = q.organization_id
                and pi.user_id = auth.uid() and pi.app = 'ol'
                and pi.enabled and not pi.must_change_password
                and exists (select 1 from pigskin_team_v1.apps a
                            where a.team = pi.organization_id and a.app = pi.app and a.ready)
            )
          )
      )
    )
    or (
      bucket_id = 'def-id-images'
      and exists (
        select 1 from public.def_questions q
        where (
            -- CHANGED (def only): erased/wide references join the
            -- replicated branch so a replicated bank's player frames
            -- keep signing; the original stays listed for staff.
            (public.pigskin_detail_obj(q.detail) ->> 'erasedImagePath') = objects.name
            or (public.pigskin_detail_obj(q.detail) ->> 'wideImagePath') = objects.name
            or ((q.detail ->> 'imagePath') = objects.name or q.image_url = objects.name)
          )
          and public.pigskin_can_read_org(q.organization_id)
          and (
            public.org_role_in(q.organization_id, array['owner','admin','coach'])
            or (
              -- CHANGED (def only): granted players additionally need
              -- the classification/reveal gate, so a replicated
              -- original is not readable before answering.
              public.pigskin_def_player_image_readable(objects.name)
              and exists (
                select 1 from public.player_identities pi
                where pi.organization_id = q.organization_id
                  and pi.user_id = auth.uid() and pi.app = 'def'
                  and pi.enabled and not pi.must_change_password
                  and exists (select 1 from pigskin_team_v1.apps a
                              where a.team = pi.organization_id and a.app = pi.app and a.ready)
              )
            )
          )
      )
    )
  );

-- In-transaction verification: helper shape, policy narrowings present,
-- qb/ol branches intact, no anon/public execute on the helper.
do $$
declare
  v_qual text;
  v_helper_refs integer;
begin
  if not exists (
    select 1 from pg_proc p
     where p.pronamespace = 'public'::regnamespace
       and p.proname = 'pigskin_def_player_image_readable'
       and p.prosecdef) then
    raise exception
      'def-original-storage verify: helper missing or not security definer';
  end if;
  if has_function_privilege('anon',
       'public.pigskin_def_player_image_readable(text)', 'execute')
     or has_function_privilege('public',
       'public.pigskin_def_player_image_readable(text)', 'execute') then
    raise exception
      'def-original-storage verify: helper executable by anon/public';
  end if;
  if not has_function_privilege('authenticated',
       'public.pigskin_def_player_image_readable(text)', 'execute') then
    raise exception
      'def-original-storage verify: helper not executable by authenticated (policy evaluation would fail)';
  end if;

  select qual into v_qual
    from pg_policies
   where schemaname = 'storage' and tablename = 'objects'
     and policyname = 'pigskin_school_media_read_v1'
     and cmd = 'SELECT' and permissive = 'RESTRICTIVE';
  if v_qual is null then
    raise exception
      'def-original-storage verify: restrictive policy missing after alter';
  end if;
  v_helper_refs :=
    (length(v_qual) - length(replace(v_qual,
      'pigskin_def_player_image_readable', '')))
    / length('pigskin_def_player_image_readable');
  if v_helper_refs <> 2 then
    raise exception
      'def-original-storage verify: expected 2 helper references in policy, found %',
      v_helper_refs;
  end if;
  if position('erasedImagePath' in v_qual) = 0
     or position('player_identities' in v_qual) = 0
     or position('pigskin_team_v1' in v_qual) = 0
     or position('qb-id-images' in v_qual) = 0
     or position('ol-id-images' in v_qual) = 0 then
    raise exception
      'def-original-storage verify: policy lost a required clause';
  end if;
end $$;

commit;
