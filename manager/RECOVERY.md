# Reboot recovery: the acceptance test

Goal (Eddie + ChatGPT, Dec 4 2026): after closing everything and rebooting, Eddie starts Manager and says "Good morning, where are we?", and Manager rebuilds the whole picture from files alone.

## Steps for Eddie
1. `bash ~/Development/Active/Skadoodle/policy-staging/bring-everyone-back.sh` (reopens Manager + all agents).
2. In the Manager window: "Good morning, where are we?"

## Steps for Manager on "where are we"
1. Read manager/STATUS.md, AGENTS.md, DECISIONS.md, the tail of ACTIVITY.log.
2. Read each department's STATUS.md (paths in AGENTS.md).
3. Check the runner: ~/Development/Active/Skadoodle/.runner/logs/runner.log (tail) and .runner/queue (stuck jobs).
4. Git state per app: branch, last commit, unpushed commits.
5. Ask Eddie only for App Store Connect status (never trust notes for that).
6. Answer: what's live / in review / in progress / waiting on Eddie, most urgent first.

## Things that live only in Manager's session (redo after a restart)
- Trivia Phase A hourly waves (cron, Dec 4, Eddie option A): each hour, resume the finished wave (trivia-produce-resume), create the next (trivia-wave-run), and message trivia-waves the folder. Stop when every subject is ≥30 nights ahead. Re-create with CronCreate "17 * * * *".

## Test log
| Date | Result | Gaps found |
|---|---|---|
| (not run yet) | | |
