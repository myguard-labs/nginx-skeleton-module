# fixture: secrets-undeclared-scalar

A member with `on: workflow_call` in one line declares no secrets, so the one that
the caller passes is refused. `secrets` must go red.
