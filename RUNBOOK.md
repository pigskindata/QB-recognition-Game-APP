# Teams apps fix stack — deploy runbook (Dec 29, 2026, Tommy override 8:18 AM EST)

Identity: Supabase pigskin-varsity (oexwdevhpxakuahzadsl) via GitHub pigskindata /
founder@pigskindata.com. Stop if Gmail/personal identity appears. Vercel via GitHub
pigskindata. No messaging anyone, no spending. No live room open during the window.

Client commits are STAGED LOCALLY, not pushed (new clients fail closed until SQL is in):
- QB d040320 on varsity-business-live (462bc6b fix stack + Conflict clicks-equal-options fix Dec 29 10:19 AM EST; base a0d45bc). NOTE: server-scoring-fix.sql was updated for two-tap conflict partial credit after the deploy-sql-dec29 branch was cut (63e0f28) — refresh that branch copy before applying. — push: git -C ~/workspace/repos/QB-recognition-Game-APP push business HEAD:main
- OL 416063e on fix-ol-coach-host-join (base e3859aa) — push: git -C ~/workspace/repos/OL-recognition-Game-APP push business HEAD:main
- Defensive 6b0054a on def-business (base c7489d3) — push: git -C ~/workspace/repos/Defensive-recognition-Game-APP push business HEAD:main
Remote mains verified at bases Dec 29 ~8:25 AM EST. Each commit = all five client
patches (admin-practice-not-saved, live-room-participants, live-room-host-events,
server-scoring, answer-key-withholding), founder author, syntax pass, Defensive
tests 55/55, staged trees byte-identical to verified throwaway clones.
Per-repo split patches sit beside this file if a re-apply is ever needed.
If any SQL precheck aborts: stop, report exact error, do not push clients, do not
force. Local commits can be reset to bases to restore clean trees.

## SQL order (Supabase SQL Editor, one file per run, whole file)
All files in ~/workspace/goals/qb-ol-and-defensive-recognition-apps/hidden_files/
1. live-room-participants-fix.sql
2. live-room-host-events-fix.sql (aborts without participants)
3. results-org-binding-fix.sql
4. results-points-time-fix.sql (3/4 any order)
5. Pre-apply read-only queries in server-scoring-fix.sql header lines ~98-127
   (columns; QB/OL/Defensive key-coverage counts — playable rows with unresolvable
   keys would start failing saves; stop and report surprises).
6. server-scoring-fix.sql
7. Pre-apply read-only queries in answer-key-withholding-fix.sql header lines
   ~127-145 (question SELECT policies = two known per table; results UPDATE
   admin-ALL only; four triggers present).
8. answer-key-withholding-fix.sql
9. IMMEDIATELY push all three client commits (commands above). Server-scoring +
   answer-key SQL reject old-client inserts, so minutes matter. Confirm Vercel
   deployments Ready (GitHub pigskindata identity) and live bytes contain new code:
   qb-recognition-game-app-rosy.vercel.app, ol-recognition-game-app.vercel.app,
   defensive-recognition-game-app.vercel.app; teams.pigskindata.com unchanged/working.
10. Pre-apply live policy read in defensive-original-frame-storage-fix.sql header
    lines ~110-128 (storage.objects policies; original/erased collision count = 0).
11. defensive-original-frame-storage-fix.sql (LAST, only after new Defensive
    client is live — old client signs originals at bank load).

## Verification readbacks (separate single exact queries after each set)
- Participants: table live_room_participants exists, RLS on, 4 policies
  (read own or staff / join as self / heartbeat own / leave own or staff),
  in supabase_realtime publication, no anon grants.
- Host events: table live_room_events, RLS on, 2 policies, trigger
  live_room_events_guard, 3 unique indexes (round token/round index/game-over),
  in realtime publication, SELECT+INSERT only for authenticated.
- Org binding: triggers qb/ol/def_results_org_binding + function
  results_org_binding_guard.
- Points-time: constraints qb/ol correct_domain + points_time,
  def correct_domain, all NOT VALID (do not validate).
- Server scoring: picks column on qb/ol/def_results; triggers
  qb/ol/def_results_server_scoring.
- Answer key: functions pigskin_player_questions, pigskin_reveal_answer;
  triggers answer_key_payload_guard + answer_key_live_window_guard x3;
  question-table SELECT policies staff/admin only (no player clause).
- Defensive storage: function pigskin_def_player_image_readable; restrictive
  pigskin_school_media_read_v1 narrowed for def originals only.

## Live reps (exact live build; name performed vs pending)
Signed-out privacy; North/South branding + isolation; admin practice/learn leaves
counts/board unchanged; ordinary North timed/Learn/live saves QB/Trench/Defensive
with formula-matching points; player bank carries no answer key, practice/Learn
save-then-reveal feedback, live reveal only after host reveal; live room
host/player snap-reveal-next-finish, fake broadcast ignored, late-join/reconnect;
forged cross-org question/session insert rejected, forged points
recomputed/rejected, no-picks/malformed rejected; Defensive erased/wide play,
original denied pre-answer and revealed after, South/QB-only denied; coach
authoring sees full key. Ordinary-player reps use existing proof accounts; if one
truly needs Tommy's hand sign-in, name that one step pending, do not loop sign-ins.

Residuals after stack: sacrifice-rep product rule, reset rep, ordinary-player
pause rep. Loop stops only when reps pass; do not disable cron without proof.
