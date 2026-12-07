# YoNYC status board

Owner: Manager / VP (Claude, session "skadoodle-19"). Eddie reads this; one page, most urgent first.
Last updated: 2026-12-07 ~1:20 AM ET (SIN section).

## SIN security batch 1: DONE Dec 7 8:16 AM
Deployed, lint clean, Eddie tested sign-in and the members list. Also: nameless (***) members hidden from the list, profile buttons centered. Commit 11adf7b, pushed to private GitHub. sin-data-noexec.conf confirmed active by the deploy log. Next: batch 2 (see manager/sin-sql-audit-2026-12-07.md; a copy is in ~/Development/Archive/SIN-code-and-db/).

## Morning Dec 7 list: ALL DONE by 8:45 AM
Installer run (app-upload factory). IMOW 1.3 site patch live (release 1796649543942000). Trivia docs commit 75b4d45, pushed. App ID description renamed to "Trivia Factory". Google 2SV was already on (yonycapps@gmail.com, phone). Oracle budget "sin-free-guard" $1/month with an alert at $0.01 actual spend (account is Pay As You Go). Trivia 1.1.1 (2) TestFlight upload running.

## (old) URGENT for the morning: SIN security batch 1
The overnight read-only audit (manager/sin-sql-audit-2026-12-07.md) found holes the Dec 7 lockdown missed:
- `sql` in ratings.php runs any SQL, signed-out.
- An email-login SQL injection can sign in as Eddie.
- setExpertMode & co. let anyone change anyone's privileges.
- get_recent_members dumps every member's phone and email.
Fix: start an Archive session (cd ~/Development/Archive && claude), point it at the audit file, do batch 1 and deploy. That rule is why it wasn't fixed overnight (no Archive edits from this session; deploying untested login changes with nobody awake was also too risky). The access-log scan on Dec 7 showed no use of the commands it checked, but it didn't cover these.

## MORNING Dec 7: Eddie's steps (he asked for minimal involvement)
1. App ID rename (2 min, portal): developer.apple.com/account → Certificates, IDs & Profiles → Identifiers → "XC maxsdad TriviaFactory" → Description "Trivia Factory" → Save. A label only; signing is unaffected.
2. Installer, once (plain Terminal): `sudo bash ~/Development/Active/Skadoodle/install.sh`. CHANGED: app-upload.sh gains "factory" (archives Trivia Factory 1.1.1 (2) from a clean worktree pinned at f61b871 with version overrides; no commits, main checkout untouched). Then Claude queues the TestFlight upload itself.
3. IMOW 1.3 site patch: `bash ~/Development/Active/WhereWuzi/AppStore/web-imow13.sh`, then answer y.
4. Trivia docs commit (the trivia-factory session's 5 staged files; its own commit was refused): `git -C ~/Development/Active/NYCTrivia-factory commit -m "Docs: 7 Dec fx deploy record"`. Staged only; the ~1,100 modified question files are NOT staged (trivia-waves' work).
5. Google 2-step verification (due Dec 12): the Google Cloud console showed a yellow banner when the SIN GCP project was created. Without 2SV, the account loses console access, including YoNYC's projects (Firebase hunzee-4fde2, etc.). Turn it on at myaccount.google.com → Security → 2-Step Verification, on the account signed in to the console. Also the Oracle $1 budget alert: click-through with Claude.

## Trivia Factory server (Dec 7 ~2:30 AM)
- DEPLOYED by Eddie (typed DEPLOY in Skadoodle/trivia-fx-deploy.sh): the 6 fx_* account-fix functions from f61b871 (== 7732de6), no extra CPU (f1290d6 reverted in 3d9996e). Emulator suite 135/135. Token used once and removed.
- Lesson: firebase-tools passes only the .env file to the code at deploy time, so TRIVIA_FACTORY_FUNCTIONS=on must go in functions/.env.hunzee-4fde2 (temporarily), not the shell.
- Pending: Eddie's on-phone delete test, then the factory-delete-timing job. The trivia-factory session's doc commit (deploy record + corrected instructions; staged) was refused by its permissions; it needs Eddie's commit, along with SAME_DAY_RELEASE.md. Do NOT commit it on its behalf.

## Shuffleboard Ratings / SIN (Dec 6)
- Eddie wants SIN + the ratings app back, likely with a fresh iOS app. Findings: manager/shuffleboard-restore-2026-12-06.md. Pick: Oracle Always Free VM (Firebase can't run PHP/MySQL). Not a launch prerequisite.
- Eddie making the SIN GitHub repo PRIVATE (it held passwords + member contacts). He'll explain the plan in a Facebook post to the ~1,000-member shuffleboard group.
- 14:28 SIN LIVE at http://129.159.179.197/sin/ (Oracle Ashburn, VM "SIN", E2.1.Micro 1 GB, Ubuntu 24.04, PHP 8.3, MariaDB 10.11; account upgraded to Pay-As-You-Go by Eddie, Always Free limits only). All tests pass: 156 tables, 7,928 players, ratings thru 2026, photos, API /sin/api/players. Built via Skadoodle/sin-vm.sh (Cloud Shell) + runner job sin-restore. SSH key ~/.ssh/sin_oracle; DB password only in /root/sin-db.env on the VM.
- 19:20 SIN at https://sin.yonyc.app/sin/ (GoDaddy A record, Let's Encrypt). Shuffleboard Ratings 1.0.1 (4) WAITING_FOR_REVIEW. Done today via archive-4f + runner deploys: PHP 8 count() fixes, FB login off (old FB app can't add Login), unsafe password reset off, new welcome screen + Google sign-in (GCP project sin-shuffleboard, published) with one-tap "Are you X?" linking (honor system; logged in sin_link_log), 1-year remember cookie, visitor counter (distinct people), sponsor/ConSINtration use uploaded mugs. Migrations in deploy.sh: 001/003 link Eddie's 2 Gmails to tsn_user 72; 002 stripped ALL admin powers (incl. Eddie, his call). Eddie posted in Fast Eddie's Shuffleboard Corner.
- Dec 6 night to Dec 7 ~1:20 AM (archive-18, all deployed, Eddie approved each one): Google photo offer + sign-in nudge; Bowers upload = any signed-in member (honor system), server-checked, .csv/.txt only, one transaction, result shown; sin_data can't run PHP (Apache conf; scan found nothing planted); new intro screen (photo, greeting, last visit, 6 tiles: Ratings|Tournaments / Add player|Add tournament / Rate|Something else, visitor counter, sign-in invite for look-arounds); shared sinAskSignIn prompt at ~20 gated spots; cache busting (?v= per deploy + Cache-Control); player list, profile popup (sparkline, medal pills, commenter mugs), sponsors grid, menus (card on desktop, bottom sheet on phone), My Info card, device_type recorded on every sign-in, keyboard-on-tap fix.
- SECURITY LOCKDOWN (Dec 7 ~1:15): the server had no checks on admin commands. Now the Admin panel is blank and Eddie-only; old admin actions are disabled for everyone (clearNewPlayers, notifications, superpowers/privileges, etc.); callFuncs whitelisted; sql_SELECT replaced by named chart queries (chart_queries.php); kill_file only deletes temp fliers. Access-log scan: 0 hits; no admin-flag accounts. Wider SQL injection in other commands remains (old code): fix before or after ratings day.
- GitHub backup: eddienorton/shuffleboard-information-network (PRIVATE), pushed through 8137fb8 (lockdown included) by the sin-backup runner job; ops/sin-restore/ = redacted copies of the deploy scripts.
- archive-18 has closed (Dec 7 ~2:50 AM). The next SIN work needs a new Archive session (Eddie: cd ~/Development/Archive && claude). First job: an inventory and batch plan to close the remaining SQL injection (Eddie ok'd it Dec 7).
- Dec 7 plan (Eddie): rename the App ID description to "Trivia Factory"; Trivia 1.1.1 to TestFlight (staging only; app-upload.sh "factory" case staged, needs the installer + Eddie's commit of the trivia docs first); Google 2SV by Dec 12; Oracle $1 budget alert; IMOW 1.3 site patch. Eddie: Bowers upload fine as-is (ratings go back to 2002), no rush concern, banner already posted.
- SIN next: open one Analytics chart (rewired; done, works); test Upload Bowers with the 2026 file before the 2027 file arrives (~500 visitors this week); check that the 1 GB VM handles the rush; Coin Toss banner made (experiments/sin-banner/sin-is-back.png), Eddie to post.
- SIN open: ratings app repo has no remote; $1 Oracle budget alert; 5 legacy PHP files fail lint (unused). SIN is NOT YoNYC, free app.

## Dec 6 morning
- SUBMITTED 10:17 AM: WhereWuzi 1.1.1 (2) (photo viewer: zoom, swipe the day, map strip, History "Photos (N)"; feature/photo-viewer 32a54f3) and Nearest Bathroom 1.1.1 (4) (free-drag tray, filled prev/next arrows; release/1.1.1 0aa2305). Both WAITING_FOR_REVIEW. Bathroom drag not hand-checked yet.
- Subway 2.0.2 (136) = Nearby card flash on tap, nearby-card-flash e666794 in wt-dfbs, tests green. Submit after Apple clears 2.0.1 (What's New not drafted yet).
- Backups DONE 11:11 AM: Bathroom (eddienorton/NearestBathroomNYC, in git-push-all), website (eddienorton/yonyc-website), HQ files (Skadoodle repo, branch minimal-restart, 1a5b3bf; runner job hq-backup re-commits + pushes them and the site). manager/private never committed. YoNYC-Marketing still not backed up (large; cloud drive later).
- IMOW 1.3 LIVE 11:19 AM (tag v1.3, merged to master, pushed). Site patch staged for the typing option (WhereWuzi/AppStore/website-imow13.patch; Eddie runs `bash ~/Development/Active/WhereWuzi/AppStore/web-imow13.sh` on his go). Raise it in the "all live" wrap-up, not before.
- 11:08/11:09 AM: Subway 2.0.1 and IMOW 1.3 In Review. Hourly cron "RELEASE WATCH" submits 2.0.2 when 2.0.1 is live.
- New runner jobs: bathroom-tests, wuzi-viewer-shots; app-upload + asc-submit accept "bathroom". Bathroom agent: nearestbathroomnyc-6d.

## Tonight (Dec 5) in one glance
- **Waiting for Review (ASC API, 10:30 PM):** IMOW 1.3 (2) submitted 7:27 PM; Subway 2.0.1 (135) submitted 9:09 PM; Trivia Factory 1.1 (1) since Dec 4 5 PM (manual release; its approval = Day 1). Eddie hears from Apple first (email + ASC); act on his word.
- WhereWuzi 1.1 and Nearest Bathroom 1.1 are live. All repos pushed 9:15 PM (git-push-all). Standing rule: push right after commits, don't defer.
- Subway 2.0.1 = branch directions-from-bus-stop (4ca2332): bus stop pick → start, Change list includes buses, nearest stop of any kind default, spin fix, estimated movement underground. 1023 unit + UI tests passed. Deferred visuals (pulse, labels, greyed stations) → talk with Eddie after this version.
- Xcode Apple sign-in expired once (upload failed "missing Xcode-Token"); Eddie re-signed in. If upload fails that way again, same fix.
- Trivia timing test (SNL, one night): 5 drafts → 4 approved (Vick rescued by Eddie in Studio), 19 min wall-clock serial, 328k tokens; a full night ≈ 30 min / ~550k tokens serial. Content runs to Jan 29 (SNL) – Feb 2 (TV) with a Dec 7 launch. Eddie: don't widen production until downloads justify it; data-built "filler" questions parked.
- Apple 4.3 history now in NYCTrivia-factory/docs/APP_REVIEW_HISTORY.md (7 gaps for Eddie, no rush).
- App bet #3 "Uptown" (experiments/app-bet-3): Swift build paused for usage; a phone-browser sketch (sketch/index.html) sent to Eddie. Resume the real build after the Friday 10 AM usage reset. Hallways critter idea: Eddie says leave it be.
- Studio bug logged (search field under title bar) in FACTORY_FRICTION.md.

## Start here (a fresh Manager session)
1. You are Eddie's VP/#1 for YoNYC, not only operations. Read in order: this file, `manager/private/founder-brief.md` (his why, portfolio view, Day 1 framing), `manager/DECISIONS.md`, `manager/AGENTS.md`, `manager/RECOVERY.md`, `manager/private/finances.md`, `manager/private/promo-codes.md`.
2. Re-create the hourly Trivia cron (session-only, it dies with the old session): CronCreate "17 * * * *" with the Phase A wave prompt (see RECOVERY.md). Stop once all subjects are ≥30 nights.
3. Eddie's style: decisions only, one step at a time, plain words, no "enjoy the ride", short Terminal steps in order. Never ask him to paste output; read the runner logs.

## Open with Eddie right now
- **App bet #2 PARKED Dec 5** (Eddie: loved it, hard sell, distraction now; see DECISIONS).
- ~~App bet #2 RESULT~~ (done 23:25, ~17 min, ~196k tokens):** "Countback". Pick dinner time, add dishes; it plans backward around your real kitchen (one oven temp, burners, hands), then Cook Mode counts you through it. 36 dishes, 4 sample meals, local-only, $4.99. VP verified: 35/35 tests pass (re-run myself); screenshots look like a real app. Gaps: editors never tapped, notifications unverified, no device run; it asks for notification permission on opening a plan (should ask at Start Cooking); one screenshot shows the big time wrapping awkwardly. VP verdict: not a fluke, a credible paid idea with a solid engine; not release-ready; not NYC, but fits "one price, no ads". Next step is Eddie's call: look at it in the simulator.
- **App bet #2 (overnight Dec 4→5), original brief:** testing whether IMOW was a fluke. A fresh background agent (no YoNYC briefing) got ChatGPT's reconstruction of the original prompt word for word, plus a logistics note: work only in Skadoodle/experiments/app-bet-2, don't read other app folders, no commits/publish. Morning: review its README + build, give Eddie a straight verdict (App Store-worthy? fits YoNYC?). Note the minor context leak: a subagent may see the Skadoodle CLAUDE.md and memory. If this session dies, the agent dies too; check the folder.
- **Subway 2.0 DRAFT film** (overnight): all 10 takes good; yonyc-web rendered/rendering the draft (16x9 + 9x16) in YoNYC-Marketing/08-finished-videos/simple-subway-nyc/drafts/. It cuts S7 before Start Journey because of debug badges in journey mode. SSNYC: Debug-only, never in Release; -storeLook fix staged. For a journey shot: Eddie runs `sudo bash ~/Development/Active/Skadoodle/policy-staging/runner/install-runner.sh` (adds the new job ssnyc-retake-s7 and makes the staged asc-sales fix live), then Manager queues ssnyc-retake-s7. Only after Eddie has seen the draft.
- **Hallways purpose:** next project, WITH Eddie in the loop (his call). Not overnight.
- ~~WhereWuzi field test~~ PASSED Dec 4 evening (walk, Totals, places all right). Only nit: Westville shows as Lucinda's next door (backlog only, sent to wherewuzi-0a).

## Needs Eddie (decisions, no rush)
1. ~~Day 1 date~~ DECIDED Dec 5: Trivia Factory releases the day Apple approves. Calendar reset to release day (night 1 = 5 questions, no previous shows), then Eddie taps Release. Brand film later, separately. Release-day plan: yonyc-web (YoNYC-Marketing/09-publishing/day-1/2026-12-05-trivia-release-day-sketch.md), backend steps: trivia-factory. PREP COMPLETE Dec 5 (trailer end frames, web copies, plain-screen thumbnail, site patch, YouTube/FB/email drafts). Pending: trivia-launch-preflight + trivia-emulator-tests jobs (need install-runner). Price confirmed by Eddie: $4.99 once (one app replacing the old $1.99 single-topic apps).
2. **Brand film direction:** A Fifty Years / B Made in NY / C Workshop / **D combined (yonyc-web + VP lean)**. Its job (Eddie): first YoNYC ad = his story + philosophy ("Pay once, or free. No ads. No subscriptions.") + the kind of apps.
3. **Website contact:** Eddie's personal email is on 46 site pages; swap to a YoNYC address before Day 1. Also: the maker line ("Eddie Brayman"), Individual vs Organization seller account.
4. Trivia: weekly AI-approval spot-check + recurring "for a person" items (St. John the Unfinished, charlotte russe, q-snlc-025, q-snle-012, q-crke-006 Don Imus).
5. IMOW: field checklist; Age Rating due Jan 15; China declaration due Jan 31.

## Apps
| App | Live | Next | Agent | Notes |
|---|---|---|---|---|
| Simple Subway NYC | 2.0 (134) since Dec 3 | 2.0.1 (135) Waiting for Review since Dec 5 9:09 PM | "Sancho Anywhere SSNYC review" | Top priority. Takes rerun (simulator clone fix): 9/10 good; S9-locate failed (test ended early), SSNYC fixing. yonyc-web cutting a DRAFT 2.0 film overnight for Eddie's morning review (no publishing). |
| WhereWuzi | 1.1 (live by Dec 5) | — | wherewuzi-0a | Eddie thinks it's a sleeper. |
| In My Own Words | 1.2, live Dec 4 | 1.3 (2) Waiting for Review since Dec 5 7:27 PM (typing option) | experiment65-2e | Available film live on YouTube + site. |
| Trivia Factory | not live | 1.1 (1) Waiting for Review since ~5 PM; MANUAL release | trivia-factory (code), trivia-waves (wave worker) | Release day = YoNYC Day 1. |
| Nearest Bathroom NYC | live, free | — | — | Eddie's favorite UI. |
| Skadoodle | 3.3 | PARKED (personal use) | none | CLAUDE.md trimmed; history in docs/CLAUDE-skadoodle-history.md. |

## Trivia Phase A (hourly waves)
- GAUGE CORRECTED Dec 5 (trivia-factory 7cdcbd0): reports now count Factory days from launch. With Day 1 = Dec 7: NYC 55 days, Foodie 54, SNL 54, Classic Rock 53, Classic TV 52, Sports 52 (30–31 published + 21–25 staged); first encore nights Jan 28–31. The old "Jan 1–3" was the date stamped on the last staged night in the old editions' dated sequence, NOT a stale production calendar (VP's mid-Nov explanation to Eddie was wrong; corrected). 30-day goal met for all topics; Phase A waves stop after wave 11 (ingest it, then delete the hourly cron) unless Eddie says otherwise.
- Waves 7–9 ingested overnight. As of 05:55 Dec 5: subjects 6–7 nights short of 30 (NYC 1); first empty nights Classic Rock/Classic TV Dec 29, Foodie/Sports/SNL Dec 30 (were Dec 20–25).
- Wave 10 (run-20261205-105409, 50 orders) created 05:54 and sent to trivia-waves; when it reports "all in", queue trivia-produce-resume and read the report.
- New recovery result "trim" (trivia-factory 3988bdc): story-only problems go to the one repair, then a fresh cross-check. Eddie's limits unchanged.
- Writes fixed: each wave has its own batch label (writes were capped per label).
- Content ladder (scorecard, sibling questions on Eddie's word only) queued for after Phase A (trivia-factory).

## Trivia launch-day checklist (Factory 1.1 = Day 1)
1. Publish staged nights (Eddie's go) + tf-launch-date.sh. 2. Deploy tn_publishShow + fx_getShows (NYCTrivia-factory/Editorial/staging/DEPLOY_PLAN_2026-12-flag-encores.md; emulator tests first; Eddie adds the deploy token). 3. Swap Trivia YouTube trailer to the "available" cut + site update. 4. Day 1 package (yonyc-web). 5. Eddie taps Release. 6. Generate Trivia promo codes → send Max's message (private/promo-codes.md).

## Done today (Dec 4)
- YouTube: only the best cut per app public; IMOW available film live (AI use Yes); channel cleanup done (mobile trailer check FAIL likely false; re-run channel-check Dec 5).
- Website live: release 1796429496759000 (Totals, IMOW live + film). README release-row patch staged (WhereWuzi/AppStore/website-readme-release-1796429496759000.patch), Eddie to apply when convenient.
- Sales key (Finance, 773GV68L4D) + asc-sales job live. Nov baseline $9.19 (all Subway). Report-version fix for older months staged; goes live with the next install-runner run.
- Company name: YoNYC. Promo-code ledger set up.

## Watch
- Max: one text with fresh codes for all 5 apps (Eddie, Dec 5); old codes don't matter.
- Usage: the 5-hour limit was hit at ~8:45 PM (reset 10:30). Trivia waves are the heaviest user.
- Backup gap: site-2026-11 and YoNYC-Marketing have no GitHub remote.
