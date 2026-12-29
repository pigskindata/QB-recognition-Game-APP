-- results points-vs-time + correct_count domain fix — Dec 29, 2026 3:06 AM EST run
-- NOT applied. Blocker: Tommy exact override (can ride the same approval as
-- admin-practice-not-saved.patch + results-org-binding-fix.sql).
-- Run as founder in Supabase pigskin-varsity (oexwdevhpxakuahzadsl) SQL Editor.
--
-- Why now: Learn reps saved as mode='learn' since Dec 28/29, so timed
-- practice/live points can finally be bounded by response_time server-side.
-- Client scoring audited at QB a0d45bc / OL e3859aa / Defensive c7489d3:
-- * QB: correct in {0,1,2}; max 500/correct; full credit <=1.5s, then linear
--   decay to 0 at 7.5s (DECAY 6.0). Learn: full 500/correct, no decay.
-- * OL: correct in {0,1}; max 1000; full credit <=1.5s, decay to 0 at 10s
--   (DECAY 8.5). Learn: full 1000, no decay.
-- * Defensive: points = round(1000 * correct fraction), NO time decay by
--   design (v1 pure placement accuracy), so no points/time bound is added;
--   the existing round(1000*correct_count)+6 cap already binds it.
-- * game_score is write-only (never read by any app/portal surface), left
--   alone; correct_count itself remains client-reported until picks are
--   sent and scored server-side. This set only stops a forged row claiming
--   e.g. full points at a slow time, or a fractional QB/OL correct_count
--   (QB 1.5 / OL 0.5) harvesting points the stats never count as correct.
--
-- NOT VALID on purpose: pre-Dec-29 Learn reps were saved as mode='practice'
-- with full points and response_time clamped to the answer window, so old
-- rows legitimately violate the decay bound. NOT VALID enforces every new
-- INSERT/UPDATE without rejecting history. Do NOT run VALIDATE CONSTRAINT
-- until those old learn-as-practice rows are audited/reclassified.
-- +2 tolerance covers response_time storage rounding (client sends full
-- float; a 2-decimal column could shift the bound by under a point).

begin;

-- QB: correct_count domain + points decay bound (learn exempt from decay)
do $$
begin
  if not exists (select 1 from pg_constraint
                  where conname = 'qb_results_correct_domain_check') then
    alter table public.qb_results
      add constraint qb_results_correct_domain_check
      check (correct_count in (0, 1, 2)) not valid;
  end if;
  if not exists (select 1 from pg_constraint
                  where conname = 'qb_results_points_time_check') then
    alter table public.qb_results
      add constraint qb_results_points_time_check
      check (
        mode = 'learn'
        or points <= round(500 * correct_count
                           * least(1, greatest(0, (7.5 - response_time) / 6.0))) + 2
      ) not valid;
  end if;
end $$;

-- OL: correct_count domain + points decay bound (learn exempt from decay)
do $$
begin
  if not exists (select 1 from pg_constraint
                  where conname = 'ol_results_correct_domain_check') then
    alter table public.ol_results
      add constraint ol_results_correct_domain_check
      check (correct_count in (0, 1)) not valid;
  end if;
  if not exists (select 1 from pg_constraint
                  where conname = 'ol_results_points_time_check') then
    alter table public.ol_results
      add constraint ol_results_points_time_check
      check (
        mode = 'learn'
        or points <= round(1000 * correct_count
                           * least(1, greatest(0, (10 - response_time) / 8.5))) + 2
      ) not valid;
  end if;
end $$;

-- Defensive: fraction domain only (no decay by design)
do $$
begin
  if not exists (select 1 from pg_constraint
                  where conname = 'def_results_correct_domain_check') then
    alter table public.def_results
      add constraint def_results_correct_domain_check
      check (correct_count >= 0 and correct_count <= 1) not valid;
  end if;
end $$;

-- in-transaction verification: all five constraints present
do $$
declare n bigint;
begin
  select count(*) into n from pg_constraint
   where conname in ('qb_results_correct_domain_check',
                     'qb_results_points_time_check',
                     'ol_results_correct_domain_check',
                     'ol_results_points_time_check',
                     'def_results_correct_domain_check');
  if n <> 5 then raise exception 'expected 5 constraints, found %', n; end if;
end $$;

commit;

-- After apply, reps: QB timed correct at ~6s saves (~250 pts) and a forged
-- full-points-at-7.5s insert is rejected; QB/OL Learn full points still save;
-- OL timed correct at ~9s saves (~118 pts); Defensive slow rep still saves;
-- North/South isolation unchanged. Old rows untouched (NOT VALID).
