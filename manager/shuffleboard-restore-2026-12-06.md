# Shuffleboard Ratings + SIN website: restore investigation (Dec 6 2026)
Read-only investigation by a Manager agent. Project: ~/Development/Archive/The Players - Shuffleboard; SIN repo ~/Development/Archive/SIN-code-and-db/shuffleboard-information-network (= GitHub eddienorton/shuffleboard-information-network, PUBLIC).

## Findings
- Backend: plain PHP (mysqli) + MySQL/MariaDB on cPanel at wslcenter.com/sin. Built 2016-18, parts from 2005. Facebook Login; admin checks only in the browser. No scheduled jobs.
- Saved data: sin.sql, 88.6 MB, Apr 9 2026, 156 tables, ~1.35M rows, complete, ratings through 2026. Site code SIN/ (256 files). Photos only in the Jan 2024 backup (827 mugs, sin_data.zip 4.3 GB); later photos probably lost.
- The app's API (/sin/api/) source is MISSING from every backup. Small: 2 calls (players list by year/district; ratings history per player) + photo URLs. Needs ~100 lines PHP.
- Yearly import: CSV upload through upload_ratings.php (line 1 password, line 2 year, line 3 header aux_id,lastname,firstname,district,rating,numraters). Mid-year: submitPlayer, approvePlayerRatings, fixDupe, deletePlayer, photos, tournaments, winners, fliers.
- Old domain: app 4 places (Global.swift:4, NetworkPlayer.swift:68, util.swift:11, Intro.swift:134); site ~13 lines (global.js:30, vchart/vUtil.js:1, standardLogin.php:151, index.html:31,48, public.html:4,5,18,19,32, test.html:19,31, webSocket.js:5). Facebook app domain too. If Eddie still owns wslcenter.com, re-pointing it = current App Store build works with no update (unchecked).
- URGENT: the public repo holds the DB password (SIN/constants.php), the ratings upload password (SIN/ratings_lib.php, SIN/ratings.php) and member contact data in sin.sql (emails, phones, IPs, FB IDs). Make it private; rotate both passwords on restore.
- Wipe risk once public: ratings.php sql / clear_all_players / clear_all_ratings / deletePlayer and tsn_dispatch.php kill_file have no server-side login check. Cheap guard: one server-side check or IP allowlist + nightly dumps. Nothing a new host would refuse (ran on PHP 8.3 / MariaDB 10.6).
- Guess: hosting ended on purpose ~Apr 2026; git doesn't say why.

## Hosting
- Firebase (Eddie's question): can't run the site as-is. Firebase Hosting is static only; Functions are Node/Python, not PHP; no MySQL (Cloud SQL ~$7+/mo). Firebase works only if the website is rewritten. It CAN serve a free static JSON copy of the ratings for the app.
- Free fit: Oracle Cloud Always Free VM (site + DB + API together; card required; upgrade to Pay-As-You-Go to avoid idle reclaim; limits from memory, recheck). Google e2-micro is tight. InfinityFree breaks JSON calls. Paid fallback $3-6/month cPanel.
- Recommendation: Oracle VM. Steps: Eddie makes the account; Claude installs Apache/PHP 8.3/MariaDB, imports sin.sql, restores site + photos, writes the API, HTTPS; Eddie points DNS + updates the FB app domain; test app, login, dry-run upload. ~1 day Claude + ~30 min Eddie.

## iOS rewrite
- Current screens: Intro; Player list (year, district filter, sorts, search, thumbnails); Player details (photo, division Pro <0 / Div 1 <1.5 / Div 2 <2.5 / Div 3, rank in division, rating history); Scoreboard (local). Dead code: Sign in with Apple, opponents, challenges.
- Same server, clean read-only JSON API (/api/v1/years, /players?year=, /players/{id}/ratings), one configurable base URL. ~800-1,200 lines Swift, 1-2 days + half a day API, after Eddie's screen walkthrough. Same bundle ID ships as an update.
