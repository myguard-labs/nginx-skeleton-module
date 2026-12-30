# fixture: fork-gets-pool

`member.yml` reads `vars.POOL` without the test for a fork, and a pull request
reaches it through `ci.yml`. So an ordinary pull request from a fork runs on the
self-hosted pool. Expected: `runners` exit 1.
