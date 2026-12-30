# fixture: prove-randomize-off

`TEST_NGINX_RANDOMIZE: "0"` is false in Perl, so Test::Nginx binds 1984 and not a
random port. `ports` must go red.
