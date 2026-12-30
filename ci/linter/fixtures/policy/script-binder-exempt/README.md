# fixture: script-binder-exempt

The job binds a port through `ci/tools/storm.sh`, which no list names, and declares no
band. `storm.sh` does not read `TEST_BASE_PORT` either. `ports` must report both.
