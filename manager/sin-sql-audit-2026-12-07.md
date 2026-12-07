# SIN SQL and auth audit (Dec 7 2026, ~3 AM; read-only; nothing changed)

A read-only audit (Explore agent) of ~/Development/Archive/SIN-code-and-db/shuffleboard-information-network/SIN.
This is the work list for the next Archive session. Line numbers are as of commit 5fe9917.

## Two systemic problems
1. About 150 live commands build SQL from request input: raw concatenation, or at best addslashes/real_escape_string. Every dispatcher runs stripslashes() on the request before json_decode. mysqli->query runs one statement at a time (no stacked queries), but UNION or subqueries can still read tsn_user.pswd (unsalted md5), emails and phones.
2. Commands trust the userID / user_id / tsn_user_id the browser sends, so anyone can act as any member. Only deleteNatsVideo, linkMemberToPlayer (Eddie-only) and upload_ratings.php check the remember cookie.
   **Every fix needs both:** prepared statements, AND the user id taken from sinUserFromRemember() instead of the request.

## BATCH 1: do first (shuts off arbitrary SQL, the Eddie login bypass, self-granted privileges and the PII dump)

| Command | Where | Problem |
|---|---|---|
| `sql` | ratings.php:78 → ratings_lib.php shuff_sql ~1561 | **Runs res.sql verbatim**, signed-out: any single statement, including UPDATE tsn_user. Missed by the Dec 7 lockdown (which disabled sql_SELECT in tsn_dispatch). Check its JS callers, then disable or replace with named queries. |
| `validateUser` | standardLogin.php:30 → getUserByEmail ~136 | Raw email. A UNION can return id 72 with a chosen md5: logs in as Eddie, issues a remember cookie, defeats sinRequireEddie. |
| `doesEmailExist` | standardLogin.php:22 → :102 | Raw email; a yes/no oracle leaks hashes. |
| `createAccount` | standardLogin.php:26 → :120 | Raw email, write. |
| `login` | tsn_dispatch.php:60 → tsn_user_lib ~950/838/861/883 | Raw fb_* fields and device_type; name match returns phone/email (getUserPhoneInfo ~641) plus userID. FB is off, so it can likely be disabled; check callers. |
| `setExpertMode`, `setUCTournMode`, `setFlierCols` | tsn_dispatch.php:211-221 → saveUserSetting ~557 | Value and user_id in UPDATE tsn_user: can set priv*, power, email, pswd on any row. |
| `clear_all_players`, `clear_all_ratings` | ratings.php:49,53 → ratings_lib ~231/239 | DELETE of whole tables, no input, no auth. Disable. |
| `get_recent_members` | tsn_dispatch.php:148 → getPings ~266-322 | Raw order/ascOrDesc/limits; **returns phone, carrier, email and privileges for every member**. |
| `upload_homeMedia.php` (non-SQL) | :17, :33 | Saves any uploaded file with the client's extension under sin_data/home_panes/, signed-out. The Dec 7 sin-data-noexec.conf should stop PHP running there; verify, and whitelist image/video extensions + an Eddie-only guard anyway. |

## Batches 2–14 (signed-out writes first, then reads)
2. deletePlayer, fixDupe, mergeratings (reads any server file via `path`), submitPlayer (also emails or texts opted-in members), saveEmail, clearAllRatingOKs, saveSINRatingSettings, setPlayerStatus, setPlayersStatus, deletePlayerComment / updatePlayerComment (unquoted id: `1 OR 1=1` hits every comment), postPlayerComment.
3. Tournaments: delete_tournament, add/update_tournament, update_winners, clean_events, deleteAllBracketStyles, resetWinnerTable, saveTournPlayers, saveTournStaff, saveUserMgrTourn (UPDATE tsn_user), playerIsGoing/NotGoing.
4. Brackets and fees: saveBracket, saveEventBoards, saveEventBracketStyle, make/removeChartIntroScrn, saveWeight, fee_*, add/update/delete/resetStyle (bracket.php).
5. Challenge/leagues: clear (TRUNCATE x6), deleteGame, deleteLeague, deleteLeaguePlayer, deleteAllLeagueTeams, submitGame, makeLive, add/updateLeague, addLeagueTeam(s), signupPlayerToLeague.
6. Users: saveusermsg, markusermsgAsRead, ping, logout, voicecmd, coinflip_save, updatePhone (raw userID: rewrite anyone's email/phone), addRecip, delRecip, saveRecips.
7. Ratings flow: checkWaitYes/NoPlayer, approvePlayerRatings, submitPlayerRating, deleteMyRating, addRatingPeriod, recordActivity, getDupPlayerNames, findMissingPhotos, fixBadPlayerIDs, createOldFormatPlayerPhotos.
8. Misc writes: boardmap.php (save/clear/makePublic/makePrivate), sinput.php, concentration.php (startConSIN, logScore), event_photo.php (upload, deletePhoto), deleteNatsVideo, linkMemberToPlayer.
9. PII reads: ratings getPlayers (`filter` urldecoded straight into WHERE; exposes shuf_player.email), getMyMessages, getUserHistory, getMyRecips, get_members/getmembers (`priv` injected as a column), standardLogin getPlayer.
10–14. Remaining reads (tsn_dispatch/ratings, player_rating, tournaments incl. get_tournaments' raw `datefilter` WHERE fragment, challenge/bracket/boardmap/sinput/concentration/event_photo).

## Path traversal / file issues
- player_delete_photo (ratings_lib ~2593): deletes a file named from player_id.
- deleteLeagueLogo (challenge_lib ~646): leagueID/userID.
- The event-photo upload path is built from event_id/pindex.
- fileExists (tsn_dispatch ~588) reports whether any path exists.

## Already safe or locked (Dec 7)
- sin_auth.php uses prepared statements.
- The sinDisabledCmd list is disabled.
- callFuncs uses a whitelist; chartQuery uses named queries.
- getNumNotifyRecips, get_member, getDistricts/getStates/getTournLocations, kill_file, qid, getRandomMembers, getSponsors, get_visit_info, getLastUpdateYear.

## Dead code (don't revive without fixing)
- token.php
- aspa_league.php
- upload_tournaments.php
- challenge setBoardNum
- get_last_ping cmd
- getPlayersYouRated

## Note
database.php:10's PHP-4 constructor is patched at deploy time by deploy.sh (the live site works).
