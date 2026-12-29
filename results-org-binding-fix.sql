-- results org-binding fix — Dec 29, 2026 2:06 AM EST loop run
-- NOT applied. Blocker: Tommy exact override (can ride the same
-- approval as admin-practice-not-saved.patch if he says so).
-- Run as founder in Supabase pigskin-varsity (oexwdevhpxakuahzadsl)
-- SQL Editor. Fail-closed: any precheck violation aborts the whole
-- transaction, nothing changes.
--
-- Audit basis (source, Dec 29, 2026; live DB not re-read this run):
-- * Insert policies on qb/ol/def_results bind player_user_id to
--   auth.uid() plus is_org_player / staff role / pigskin admin
--   (migration/supabase/qb_ol_schema.sql, def_schema.sql,
--   pigskin-admin-all-player-access.sql), and the Dec 28/29
--   results-integrity set capped points by claimed correct_count,
--   required session+question on live rows, and made live results
--   unique per session+player+question.
-- * Nothing binds question_id or session_id to the result's own
--   organization_id (or the session to the same app/mode). The
--   foreign keys only require the referenced rows to exist, so an
--   authenticated player could insert a result in his own school
--   referencing another school's question or game session. That
--   does not read the other school's data, but it breaks the
--   team-only record: his school's board/usage would carry a rep
--   tied to another school's bank/session, and a live row could
--   point at a session his school never hosted.
-- * Null-organization questions are the shared demo bank carve-out
--   (pigskin_school_bank_read_v1), so a null-org question stays
--   valid for any school's result. Sessions always carry an org.
-- * Session mode shape in the clients: live results ride a 'live'
--   session; practice and learn results ride a 'practice' session
--   (learn saves mode='learn' since Dec 28, 2026). Null session_id
--   stays allowed for practice/learn (session creation is
--   best-effort in the clients); live rows already require one.
--
-- Fix: one security-definer trigger function, BEFORE INSERT OR
-- UPDATE OF organization_id, session_id, question_id, mode on all
-- three results tables, rejecting a question from another org
-- (null-org demo questions allowed) and a session from another
-- org, another app, or the wrong mode family. Security definer so
-- the check reads the referenced rows directly instead of through
-- the caller's RLS view; it returns only pass/reject.

begin;

-- Prechecks: existing rows must already satisfy the binding, or
-- stop and report instead of installing a trigger over bad data.
do $$
declare n bigint;
begin
  select count(*) into n from public.qb_results r
    join public.qb_questions q on q.id = r.question_id
   where q.organization_id is not null
     and q.organization_id <> r.organization_id;
  if n > 0 then raise exception 'qb_results cross-org question rows: %', n; end if;
  select count(*) into n from public.ol_results r
    join public.ol_questions q on q.id = r.question_id
   where q.organization_id is not null
     and q.organization_id <> r.organization_id;
  if n > 0 then raise exception 'ol_results cross-org question rows: %', n; end if;
  select count(*) into n from public.def_results r
    join public.def_questions q on q.id = r.question_id
   where q.organization_id is not null
     and q.organization_id <> r.organization_id;
  if n > 0 then raise exception 'def_results cross-org question rows: %', n; end if;

  select count(*) into n from public.qb_results r
    join public.game_sessions s on s.id = r.session_id
   where s.organization_id <> r.organization_id or s.app <> 'qb'
      or (r.mode = 'live' and s.mode <> 'live')
      or (r.mode in ('practice','learn') and s.mode <> 'practice');
  if n > 0 then raise exception 'qb_results mismatched session rows: %', n; end if;
  select count(*) into n from public.ol_results r
    join public.game_sessions s on s.id = r.session_id
   where s.organization_id <> r.organization_id or s.app <> 'ol'
      or (r.mode = 'live' and s.mode <> 'live')
      or (r.mode in ('practice','learn') and s.mode <> 'practice');
  if n > 0 then raise exception 'ol_results mismatched session rows: %', n; end if;
  select count(*) into n from public.def_results r
    join public.game_sessions s on s.id = r.session_id
   where s.organization_id <> r.organization_id or s.app <> 'def'
      or (r.mode = 'live' and s.mode <> 'live')
      or (r.mode in ('practice','learn') and s.mode <> 'practice');
  if n > 0 then raise exception 'def_results mismatched session rows: %', n; end if;
end $$;

create or replace function public.results_org_binding_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_app text := tg_argv[0];
  v_question_org uuid;
  v_session record;
begin
  if new.question_id is not null then
    if v_app = 'qb' then
      select organization_id into v_question_org
        from public.qb_questions where id = new.question_id;
    elsif v_app = 'ol' then
      select organization_id into v_question_org
        from public.ol_questions where id = new.question_id;
    else
      select organization_id into v_question_org
        from public.def_questions where id = new.question_id;
    end if;
    -- A missing question row is left to the foreign key; a
    -- null-org question is the shared demo bank and stays valid.
    if found and v_question_org is not null
       and v_question_org <> new.organization_id then
      raise exception 'result question belongs to another organization'
        using errcode = '23514';
    end if;
  end if;

  if new.session_id is not null then
    select organization_id, app, mode into v_session
      from public.game_sessions where id = new.session_id;
    if found then
      if v_session.organization_id <> new.organization_id
         or v_session.app <> v_app
         or (new.mode = 'live' and v_session.mode <> 'live')
         or (new.mode in ('practice','learn')
             and v_session.mode <> 'practice') then
        raise exception 'result session does not match organization/app/mode'
          using errcode = '23514';
      end if;
    end if;
  end if;

  return new;
end $$;

-- Direct calls to a trigger function error out; authenticated keeps
-- EXECUTE so trigger invocation can never be privilege-blocked.
revoke all on function public.results_org_binding_guard() from public, anon;
grant execute on function public.results_org_binding_guard() to authenticated;

drop trigger if exists qb_results_org_binding on public.qb_results;
create trigger qb_results_org_binding
  before insert or update of organization_id, session_id, question_id, mode
  on public.qb_results
  for each row execute function public.results_org_binding_guard('qb');

drop trigger if exists ol_results_org_binding on public.ol_results;
create trigger ol_results_org_binding
  before insert or update of organization_id, session_id, question_id, mode
  on public.ol_results
  for each row execute function public.results_org_binding_guard('ol');

drop trigger if exists def_results_org_binding on public.def_results;
create trigger def_results_org_binding
  before insert or update of organization_id, session_id, question_id, mode
  on public.def_results
  for each row execute function public.results_org_binding_guard('def');

-- In-transaction verification: all three triggers present.
do $$
declare n bigint;
begin
  select count(*) into n from pg_trigger
   where tgname in ('qb_results_org_binding','ol_results_org_binding',
                    'def_results_org_binding')
     and not tgisinternal;
  if n <> 3 then raise exception 'expected 3 org-binding triggers, found %', n; end if;
end $$;

commit;

-- After applying, live reps: North practice + learn + live reps
-- still save; a result referencing a South question/session is
-- rejected; North/South boards unchanged by the rejected insert.
-- Residual by design: correct_count remains client-reported
-- (server scoring from picks is the full fix), and teammate
-- profileId presence spoofing still needs private-channel auth.
