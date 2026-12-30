# fixture: prove-band-other-name

`TEST_NGINX_PORT` comes from a variable whose name only starts with
`TEST_BASE_PORT`, so `prove` binds another port than the declared band. `ports`
must go red.
