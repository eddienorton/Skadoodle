# YoNYC status board

Owner: Manager / VP (Claude, session "skadoodle-19"). Eddie reads this; one page, most urgent first.
Last updated: 2026-12-05 ~11 PM ET.

## Dec 6 morning
- SUBMITTED 10:17 AM: WhereWuzi 1.1.1 (2) (photo viewer: zoom, swipe the day, map strip, History "Photos (N)"; feature/photo-viewer 32a54f3) and Nearest Bathroom 1.1.1 (4) (free-drag tray, filled prev/next arrows; release/1.1.1 0aa2305). Both WAITING_FOR_REVIEW. Bathroom drag not hand-checked yet.
- Subway 2.0.2 (136) = Nearby card flash on tap, nearby-card-flash e666794 in wt-dfbs, tests green. Submit after Apple clears 2.0.1 (What's New not drafted yet).
- Bathroom has NO git remote (no backup). Needs a private GitHub repo: Eddie's go.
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
