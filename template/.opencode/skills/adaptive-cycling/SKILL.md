---
name: adaptive-cycling
description: "Trigger: cycling goals, weekly planning, effort check-in, or replanning. Adapt training using actual activity and reported effort."
license: MIT
metadata:
  author: "assistant-coach"
  version: "0.1.0"
---

## Activation Contract

Load for athlete onboarding, planning, activity review, and replanning.
Read `references/workflow.md` before acting.

## Hard Rules

- Read local records first; preserve existing history and approval boundaries.
- Treat missing measurements and effort as unknown.
- Store approved decisions locally before mirroring minimal rationale to Engram.
- Verify project identity; never invent a runtime session.
- Keep secrets, raw activities, routes, and book text out of memory.
- Cite only retrieved source passages.
- Stop training prescriptions for warning symptoms.

## Decision Gates

| Condition | Action |
| --- | --- |
| Missing goal or availability | Ask one focused onboarding question. |
| Missing Strava data | Accept a manual summary and disclose the gap. |
| Missing source passage | Do not attribute advice to that source. |
| Plan not approved | Keep the accepted plan unchanged. |
| Engram unavailable | Preserve local decisions and mark the mirror pending. |

## Execution Steps

1. Read profile, plan, journal, decisions, and source status.
2. Confirm workspace identity and recover relevant Engram decisions.
3. Compare planned versus actual training and reported effort.
4. Explain proposed changes, evidence, uncertainty, and effect on the goal.
5. Apply only approved changes, retaining history and completed sessions.
6. Save the local decision and its minimal Engram mirror.

## Output Contract

Return facts, proposals, rationale, missing evidence, and one next action.
After approval report changed sessions and actual memory status.

## References

- `references/workflow.md`
