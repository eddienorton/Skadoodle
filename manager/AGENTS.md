# Agent registry

Owner: Manager. Structure (Eddie approved Dec 4 2026, after a ChatGPT/Claude comparison):
Eddie → Manager → { Marketing Lead, app agents }. App agents report to Manager directly (no Engineering Lead).
Any lead may run temporary helpers; the department's files keep its knowledge, not the helper.

| Role | Session name | Home folder | Writes its status to | Lane |
|---|---|---|---|---|
| Manager | skadoodle-19 (resume id c121747e-9296-49a3-a2f5-7cb6c447e7bd) | ~/Development/Active/Skadoodle | manager/STATUS.md, DECISIONS.md, ACTIVITY.log | Eddie's single voice; priorities, releases, permissions, runner |
| Marketing Lead | yonyc-web | ~/Development (YoNYC-Marketing, Website-yonyc-deploy) | ~/Development/YoNYC-Marketing/STATUS.md | website, videos, App Store listings, social, brand |
| Subway | Sancho Anywhere SSNYC review | ~/Development/Active/SimpleSubwayNYC | SimpleSubwayNYC/STATUS.md | SSNYC app + backend |
| WhereWuzi | wherewuzi-0a (resume id 7b1c5565-b9dc-4295-b952-9ed74aba9b34) | ~/Development/Active/WhereWuzi | WhereWuzi/docs/STATUS.md | WhereWuzi app |
| IMOW | experiment65-2e | ~/Development/Active/Experiment65 | Experiment65/STATUS.md | In My Own Words app |
| Trivia | trivia-factory | ~/Development/Active/NYCTrivia-factory | NYCTrivia-factory/STATUS.md | Trivia Factory app, editions, question factory (runs its own checking crew) |

## Rules
- Ownership: each department writes ONLY its own STATUS.md. Manager writes manager/*. Everyone may read. ACTIVITY.log is append-only (one line: date time · who · what).
- Lateral talk: routine handoffs go agent-to-agent directly (SendMessage). Decisions, anything needing Eddie, and anything public go through Manager.
- Never ask Eddie for something a file or git can answer. Eddie gives the go for publishing, uploads, deploys, deletes and permission changes.
- STATUS.md format: Live / In review / Working on / Blocked on / Needs Eddie / Last updated.
