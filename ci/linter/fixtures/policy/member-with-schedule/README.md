# fixture: member-with-schedule

A `workflow_call` member with its own `schedule:`. CI Deep already calls it, so it
runs twice, and a green run of its own looks like a part of CI Deep. `cadence` must
go red.

Workflow: `.github/workflows/build-test.yml`.
