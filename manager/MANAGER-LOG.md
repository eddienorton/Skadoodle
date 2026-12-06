# Development Manager log (cross-project): ARCHIVED Dec 1 snapshot
> Superseded Dec 4, 2026 by STATUS.md, AGENTS.md, DECISIONS.md, RECOVERY.md and ACTIVITY.log in this folder. The project table below is stale.

Kept by the MANAGER session (Claude). Per-project decisions live in each repo's docs/DECISIONS.md.
Temporary location: this session can only write inside Skadoodle/. Move to ~/Development/ when a manager session runs there.

## Operating rules (Eddie, 2026-12-01)
1. Never ask Eddie for information obtainable from Git, project files, docs, or public sources.
2. Factual questions: investigate. Only real product decisions go to Eddie.
3. Collect all agents' questions; resolve what's possible; present the rest in one prioritized list, grouped by app.
4. Persistent decision log per project; never re-ask logged decisions.
5. All requests for Eddie go through MANAGER only.
6. If a fact can't be verified, state what was checked before asking.

## Security policy decisions (2026-12-01)
- Managed policy at /Library/Application Support/ClaudeCode/managed-settings.json (root-owned).
- Added: sandbox write to ~/Library/Caches/org.swift.swiftpm/ only (fingerprints dir stays protected).
- Added: exact per-simulator testmanagerd sockets via root-owned update-test-sockets.sh. In practice unreliable (simulators reboot), so the approach is abandoned: Eddie runs full simulator suites at milestones.
- Added: permissions.allow "Bash(xcodebuild *)" (still sandboxed).
- Rejected: wildcards, broad directories, allowPty. No further security changes on 2026-12-01.
- Backups: managed-settings.json.bak-20261201, .bak-20261201-xcodebuild, backups/ (by the helper).
- Regression test: ~/Development/claude-policy-tests/policy-regression-test.sh (11/11 pass).
- Per-command xcodebuild flags in use: OTHER_SWIFT_FLAGS=-disable-sandbox, -IDEPackageSupportDisableManifestSandbox=YES (never written to Xcode prefs).
- Known sandbox limits: Firebase xcframework signature check blocks Release builds (SSNYC); network allowlist is GitHub only.

## Standing process decisions
- App Store distribution, not TestFlight.
- Agents never submit, upload, push, or uninstall without Eddie's explicit go.
- Device installs and uploads are done by Eddie via Xcode (devicectl and altool are policy-denied).
- Restarting sessions: /exit, then claude --continue (in the project dir).

## Projects
| App | Repo | Branch | State |
|---|---|---|---|
| SimpleSubwayNYC | ~/Development/Active/SimpleSubwayNYC | release/2.0 @ 8e24686 | 2.0 (116) committed and builds (Debug). Awaiting milestone suite, field test, decisions. Replay code on debug/nov29-replay. |
| In My Own Words | ~/Development/Active/Experiment65 | 1.2-book @ 7c30989 (version 1.2 (4)) | 1.1 (3) failed the field test. Fixes a–f done. Next: version 1.2, Eddie's suite run, field-test build. PDF not yet copied. |
| WhereWuzi | ~/Development/Active/WhereWuzi | release/1.0.1 @ 22b6542 | Submission-ready pending the iPhone field test. No git remote (no off-machine backup). |
