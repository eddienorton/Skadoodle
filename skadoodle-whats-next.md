# Skadoodle: State of Play & What's Next
_Drafted July 21, 2026 — while Eddie made coffee_

Purpose of this doc: step back from feature work for a minute, look honestly at where two years of effort have actually gone, and figure out what deserves the next chunk of time. Not a spec, not a to-do list for the app itself — a thinking document. Read it over coffee, mark up what's wrong or missing, and we'll turn whatever survives into an actual plan.

---

## 1. Where things literally stand right now

- **3.3 is live.** Confirmed via App Store Connect: Ready for Distribution as of July 19, 2026, 5:49 PM. Full cycle — Prepare for Submission 9:30 AM → Waiting/Ready for Review 12:44 PM → In Review 4:52 PM → Ready for Distribution 5:49 PM — all in one day, no overnight wait.
- **Pattern update:** 2.7, 3.1, and 3.2 all cleared overnight ("submit ~4 PM, live by ~1 AM"). 3.3 broke that pattern in the other direction — submitted late morning, live by evening, same day, in about 8h19m total. Worth watching whether same-day clearance is becoming the norm rather than a one-off.
- **3.3's actual payload:** a full pen pressure/taper overhaul (the "no changes after the ink is laid down" rule, applied pen-by-pen across the entire roster), recent-colors reordering on actual use instead of on tap, a real bug fix for oversized background images leaking into `.skadoodle` files, and the `joinedAt` backfill finally getting run for real.
- **The app is, by any honest measure, deep.** Not "deep for a solo indie project" — deep, full stop. Multiple pen-rendering engines, a full social gallery with pagination/search/follows, a from-scratch daily-contest mechanic with blind submission and timed reveal, a video export pipeline built specifically for a second use case (TikTok), a whole ornamental "game-chrome" visual system for one tab. This is the product of real, sustained craftsmanship.

---

## 2. The two-year arc — what I can see, and what I can't

The connected project folder's git history only goes back to **June 13, 2026** (Initial Commit) — about five weeks of commits, ending at 3.3. But that history *starts* at version **1.9b2**, not 1.0. That means Skadoodle already had a substantial run of versions (something like 1.0 through 1.8-ish) before this repo's own visibility window even begins. The five weeks I can see are almost certainly the *most recent, most intense* sprint of a much longer story — not the whole story.

**What the visible five weeks tell me:** the pace has been relentless. Dozens of point releases (1.9 → 2.0 → 2.1 with ~16 sub-builds → 2.2 → 2.3 with ~8 sub-builds → 2.4 → 2.6 → 2.7 → 2.8 → 2.9 → 3.0 → 3.1 → 3.2 → 3.3), each with real fixes, real features, real device-testing loops. This is not a project that's been neglected or drifting — it's been worked on essentially daily, at a pace most teams (not solo devs) would struggle to sustain.

**What I genuinely can't see, and need from you:** the prior ~2 years — what else shipped, under what names, what happened to each one (downloads, reviews, App Store fate), and whatever pattern you've already noticed about why things didn't break out. That context lives in your head, not in this folder. Questions on that below in Section 8 — worth answering even roughly, because it changes what "what's next" should mean.

---

## 3. What's actually built (the honest inventory)

**Drawing engine**
- 20+ distinct pen types across four categories (Basic, Paint, Pattern, Dual Tone), each with genuinely different rendering logic — not palette swaps.
- Full layer system: reorder, hide/show, opacity, duplicate, extract-as-stamp, extract-all-as-stamps via Vision segmentation.
- Stamps: emoji, photo (with object extraction), text (12 fonts, bold/italic, alignment, shadow), doodle-stamps (draw your own reusable stamp).
- Background images with live effects (opacity/blur/brightness/saturation), pinch-zoom/pan editing, object extraction.
- Timelapse video export — chapter-break pause markers, and (the newest piece) a target-duration control (10s–90s presets) built specifically so exports can be shaped to match short-form video platform norms.

**Social / community**
- World Gallery: Everyone / Following / Search feeds, all Firestore-paginated correctly (after a real pagination bug was found and fixed).
- Profiles, follows, likes, comments, artist strips.
- AI captioning — two-phase (instant on-device Vision, silently upgraded by Gemini).

**Daily Doodle** (the newest major system, still pre-critical-mass)
- One shared daily prompt, blind submission, next-day reveal, forced Yes/No voting, a permanent Past Winners archive.
- A full year-ahead content calendar (365 hand-picked daily subjects, holidays included) with a year-over-year fallback so it never needs re-seeding.
- An entire "game-chrome" visual redesign for the Today tab — gold bezels, ribbons, rank medals, a shimmer animation that took roughly six rebuild attempts before it actually rendered.

**Personal**
- Private gallery, re-editable `.skadoodle` file format, calendar view (now folded into Today tab), Settings, account management.

This is, in short, a **complete, technically sophisticated product.** That's not in question. What's in question is everything downstream of "it exists."

---

## 4. Where the effort has actually gone (the part worth sitting with)

Looking at the last five weeks specifically: an enormous share of engineering time went into **pen physics** (pressure curves, taper timing, "no mystery changes after the stroke is drawn") and the **Daily Doodle visual skin** (one card's shimmer animation alone went through something like six rewrites). Both are real craft, and both make the app better for someone already using it.

Almost none of the visible effort went into **getting the app in front of someone who isn't already using it.**

The one clear exception is the screenshot/App Store-copy planning pass from July 11 (found in `skadoodle-screenshot-plan.md`) — an 8-shot screenshot plan and two description drafts, explicitly flagged in its own notes as overdue ("none of your current keywords — daily, prompt, challenge, contest, vote — were live yet the last time screenshots were likely done"). That's the only artifact in this folder that's aimed at acquisition rather than product quality.

And you've already said the quiet part out loud, in your own project notes: *"the daily doodle thing is so meaningless til we have users."* You built a genuinely clever social/competitive mechanic — one that requires a crowd to mean anything — into an app that doesn't have one yet. That's not a criticism of the feature; it's the actual bottleneck. No amount of further polish on Daily Doodle fixes the fact that it needs people first.

---

## 5. The philosophy, and the tension inside it

"One price, no ads, ever" is a real, honest, differentiated position — it's your closing App Store screenshot pitch for a reason, and it's a good one. Most drawing apps are subscription traps or ad-soup.

But it also means:
- No viral loop is built into the monetization (no "share to unlock," no ad-driven referral incentive).
- No recurring revenue funnel to reinvest in acquisition.
- Growth has to come from either genuine word-of-mouth, App Store discovery (search/browse), or outside content (i.e., the TikTok plan) — there's no fourth lever.

That's not a reason to abandon the philosophy — it's a reason to be honest that **distribution has to be worked as hard as the product has been**, and right now it very visibly hasn't been.

---

## 6. The TikTok thread — the one growth lever that's actually been built for

This is the part of the doc that matters most, because it's the one place where product work and marketing work are already the same work.

**What's already built to support it:**
- Target-duration export (10s / 20s / 30s / 45s / 60s / 90s presets) — built explicitly because TikTok's own data favors 60–90s storytelling and the old exporter was stuck at a fixed ~16–20s.
- Chapter-break pauses that get carved out of the target duration first, with auto-bump protection so the number you set is always the number you get.
- A branded outro card (app icon, "Skadoodle," skadoodle.nyc, doodle date) baked into every export already.
- A stated creative direction: doodle timelapse synced to music — either your own public-domain-song covers, or genuine pre-1926 public-domain recordings.

**What's not yet decided (this is the real "what's next" conversation):**
- **Cadence.** Daily? A few times a week? Tied to your own drawing pace, or to a schedule regardless of pace?
- **Account status.** Fresh account, or does one already exist with any following? Is this one account or several (a Skadoodle brand account vs. a personal "watch me doodle" account — different growth mechanics for each)?
- **The hook.** A timelapse-to-music video is a *format*, not a hook. What makes someone stop scrolling — the drawing subject, the music choice, the reveal, the speed, your own on-camera presence, none of the above?
- **Daily Doodle as a content flywheel.** This might be the single best idea sitting unused in the whole project: the daily prompt + next-day winner reveal is *already* a built-in content calendar. "Here's today's prompt" and "here's yesterday's winner" are two videos a day, every day, for free, using a system you've already built — and every video is a soft ad for the app and the contest simultaneously. Worth deciding whether TikTok content and Daily-Doodle-needs-a-crowd are actually the same problem with the same solution.
- **Music rights logistics.** "Genuine pre-1926 public domain recordings" is legally clean but likely means older/unfamiliar-sounding audio; "self-recorded covers of public domain songs" solves rights cleanly too but is its own production task. Worth deciding which is the default, not deciding fresh each time.

---

## 7. What's sitting deferred (the honest gap list, not urgent, but real)

- **Firestore security rules for Daily Doodle are still client-side only** — the blind-submission privacy and the voting-window cutoff are both enforced by "the app just doesn't ask," not by the server refusing. Fine at zero scale; a real gap the moment there's an actual audience with any incentive to poke at it.
- **Multi-user-per-device gallery separation** — deliberately deferred, correctly so, but worth remembering it exists if this is ever demoed on a shared device.
- **Two known-but-unreproduced bugs** (an "empty layer" mechanism, and a one-time "drawing stopped working" incident) — not release-blocking, no fix attempted because neither reproduces on demand.
- **The device pass (screen-by-screen iPad/iPhone check)** is done for Today tab, not yet started for Gallery/Draw/Settings/Profile.

None of this is urgent. It's here so it doesn't get forgotten under the marketing conversation.

---

## 8. Questions I actually need your answers on

These are the parts I can't research my way to — they live in your head:

1. **The prior ~2 years of apps** — how many, what were they, and what actually happened to each (downloads, reviews, App Store survival, revenue if any)? Even a rough gut-check answer is useful.
2. **Is there already a pattern you've noticed** across those apps for why they didn't break out — obscurity, wrong category, no marketing muscle, timing, something else? Or does it feel different every time?
3. **Is Skadoodle meant to be "the one that finally breaks the pattern,"** or is it more of a continuation — another good app in a series, not necessarily the one that has to work commercially?
4. **What does "success" actually mean to you here** — meaningful revenue, a real user community you're part of, a portfolio piece, or genuinely just the ongoing craft of building it well? (This changes what "what's next" should optimize for more than anything else in this doc.)
5. **TikTok specifics** — existing account or fresh start? One account or a couple? Any sense yet of your own appetite for being *on camera* vs. purely showing the doodle/screen?
6. **How much time per week realistically exists** for anything beyond continued app development — is marketing/content something that gets its own dedicated time, or does it have to compete with (and probably lose to) the pull of "just fix one more pen"?

---

## 9. A few directions, laid out — not a recommendation, a menu

- **A. Content-first for a while.** Treat the app as feature-complete-enough for now, put most new hours into the TikTok pipeline (cadence, hook, Daily-Doodle-as-content-calendar), and let app development drop to maintenance mode until there's a real reason (actual users hitting actual walls) to build more.
- **B. Seed a real crowd deliberately.** Daily Doodle specifically needs bodies to mean anything. A small, deliberate push — friends, East Village network, any existing following you have anywhere — to get even 20-30 real regular users would make the whole feature (and the App Store screenshots that showcase it) suddenly honest instead of aspirational.
- **C. Close the marketing gap that already exists.** The screenshot plan and description drafts from July 11 are sitting there, already written, reflecting 3.2-era features — not yet executed, and now a version behind. Simplest, lowest-risk next move: finish that pass now that 3.3's pen work and the Daily Doodle visual redesign are both real and screenshot-able.
- **D. Some combination** — most likely honestly, given the constraints in Section 8. But worth being explicit about that instead of drifting into it.

---

## 10. Immediate, concrete, small next actions (regardless of which direction wins)

- ~~Check App Store Connect for 3.3's actual review status~~ — done: 3.3 is live as of 5:49 PM Jul 19.
- Decide, today, whether the July 11 screenshot/description plan gets executed now or gets revised first for 3.3's new material (pen redesign, Daily Doodle game-chrome) — this is now live and screenshot-able.
- Answer Section 8, even roughly — it's the actual fork in the road for everything else in this doc.

---

## 11. Real Baseline Numbers (logged July 21, 2026)

First actual data point in this document — everything above was analysis and inventory; this is the ground truth to measure future changes against.

**App Store Connect (Acquisition, window ending July 21, 2026):**
- First-Time Downloads: 23
- Redownloads: 23
- Impressions: 819
- Product Page Views: 173
- Conversion Rate: 9.43% (daily average)
- Updates: 291 — notably higher than first-time downloads for this window, which suggests an existing install base larger than "23" captures (people who downloaded before this window and have been receiving the very frequent version updates). Worth checking Analytics for a lifetime/all-time downloads figure separately to see the real total.
- Retention / Crashes by App Version: no data yet (opt-in only, not enough volume)

**TikTok (~20 posted videos, checked July 21, 2026):**
- Nearly all videos sit in the 0–90 view range; one is frozen at exactly 98.
- The most recent video (posted late July 20/21) hit 100 views almost instantly.
- Real read, not just an anecdote: TikTok pushes every new video to a small initial test batch before deciding whether to expand distribution. None of the ~20 videos have cleared that gate yet — the "instant 100" is most likely the same tiny first-round batch delivering fast, not a breakout past it. The actionable lesson isn't "what did the last video do differently," it's that the first 1–2 seconds across *all* videos need to be stronger to ever clear that gate, since that's what the test batch is scored on.

**skadoodle.nyc (Google Analytics 4, "Skadoodle Web" stream, GA4 property snoodle-68bfc, checked July 23, 2026):**
- Active users: 4, New users: 4 (zero repeat visitors in this window)
- Average engagement time: 35s, Event count: 62
- Top pages/screens shows only one row — "Skadoodle — World Gallery," 25 views, 4 active users, 63.2% bounce rate — worth checking whether the site's page `<title>` tag actually differs by page, since a single repeated title is the likely reason every view rolled up into one row instead of showing a real page breakdown.
- Separately notable: none of the four iOS Firebase/GA data streams tied to this project (`maxsdad.skadoodle` — the app's current live bundle ID — plus three older bundle IDs from earlier working names) show any data received in the past 48 hours. The live app currently isn't sending analytics events at all, as far as this property can see.

**Why this matters going forward:** any future screenshot/description refresh, ASO change, or TikTok hook experiment can now be measured against these real numbers instead of a feeling. Next check-in should pull the same data points again and compare.
