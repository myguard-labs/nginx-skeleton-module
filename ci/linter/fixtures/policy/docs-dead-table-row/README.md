# fixture: docs-dead-table-row

`.github/CI.md` has a table row for `gone.yml`, which does not exist. The row has no
path, so only a check of table rows sees it. `docs` must go red.
