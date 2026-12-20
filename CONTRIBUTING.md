# Contributing

Small project, small rules.

1. `sh scripts/install-hooks.sh` to enable the secret-scanning pre-commit hook.
2. `make demo` then `make test`. All cases must print PASS before you open a PR.
3. Fake data only: example.com addresses, no real names, hosts, IPs or keys.
4. Workflow JSON is hand-written. Keep Code node logic readable, and add a test case in `tests/run_tests.sh` for any behaviour change.
5. Pin versions. Do not use `latest` tags.
