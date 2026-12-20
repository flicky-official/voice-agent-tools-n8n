# voice-agent-tools-n8n

A runnable reference backend that lets an AI voice agent call tools (create a job, check availability) through one n8n webhook, for a generic mobile service business. Fake data only.

![ci](https://github.com/flicky-official/voice-agent-tools-n8n/actions/workflows/ci.yml/badge.svg)
![license](https://img.shields.io/badge/license-MIT-101318?labelColor=050505&color=101318)
![n8n](https://img.shields.io/badge/n8n-2.48.8-101318?labelColor=050505&color=101318)

> The CI badge uses the placeholder `flicky-official`. Replace it with the real GitHub account once the repo is published. CI has never run (UNVERIFIED).

![Architecture: two n8n flows with auth, validation, a job store and dashed failure paths](docs/architecture.svg)

The payload shape (`{tool, args}`) is generic and **not tied to any voice provider**. Any agent that can send an HTTP POST with headers can use it.

## Quickstart

```sh
make demo   # builds, starts, imports credential + workflows via the n8n CLI, publishes, waits
make test   # runs every case, PASS/FAIL per case, non-zero exit on failure
make down   # stop and delete volumes
```

`make logs` shows container logs. The demo secret is the placeholder in `.env.example` (`make demo` copies it to `.env`). Change it for anything but a local demo.

Endpoints (127.0.0.1 only): `POST http://127.0.0.1:5679/webhook/enquiry-intake` and `/voice-tools`. Mailpit inbox: http://127.0.0.1:8126. Store: http://127.0.0.1:3200.

```sh
curl -s -X POST http://127.0.0.1:5679/webhook/voice-tools \
  -H 'Content-Type: application/json' -H 'X-Webhook-Secret: demo-webhook-secret-change-me' \
  -d '{"tool":"check_availability","args":{"date":"2030-01-07"}}'
```

## Flows

* **enquiry-intake**: secret check, validate, idempotency lookup, email the owner, find-or-create person, create job, respond. The email step continues on error, so a failed email still saves the lead and the response says `emailSent:false`. A store failure still sends the email and says `saved:false`. Both failing returns 502.
* **voice-tools**: Normalise, Route Tool (`create_job`, `check_availability`, fallback 400), availability engine, find-or-create person, create job. See [docs/availability.md](docs/availability.md).

Every response carries the correlation id (`X-Request-Id` header and `requestId` in the body). It is taken from the request header or generated, and logged to the store's log sink (`make logs`).

![Sequence: happy path and email-failure path](docs/sequence.svg)

## Try the failure modes

```sh
docker compose stop mailpit      # then POST an enquiry: 200, emailSent:false, saved:true
docker compose start mailpit
docker compose stop mock-store   # enquiry: 200, emailSent:true, saved:false; availability: 503
docker compose start mock-store
```

`make test` does both automatically.

## Decisions

| Decision | Why | Tradeoff |
|---|---|---|
| One webhook per flow, `{tool, args}` envelope | Simple for any agent to call; routing stays server side | Two URLs, not one global entry point |
| Shared secret header | Trivial to set up, works in any agent config | Static secret, no rotation, no rate limit |
| Email and store independent, continue on error | Neither outage loses the other effect | Response must report partial success; callers read `emailSent` and `saved` |
| Idempotency key looked up in the store | Agent retries do not duplicate jobs | Check-then-write is not atomic; concurrent duplicates can slip through |
| Availability in a Code node, config from env | Testable, no extra service, nothing hard-coded | Logic lives in JSON; only e2e tests cover it |
| Fail closed when the store is down | Never offer slots from an unknown calendar | Availability is down during a store outage |
| In-memory mock store | Zero setup | Data lost on restart; not a real CRM |
| One retry (`maxTries: 2`) on email and store calls | Rides out blips | No backoff, queue or dead-letter |

## Claims

"VERIFIED" rows were observed in this session on one machine (n8n 2.48.8 in Docker): `make demo`, then `make test` (77 PASS, 0 FAIL, on a rebuilt stack). Nothing is timed; no performance claims are made.

| Claim | Status |
|---|---|
| `make demo` starts the stack, imports, publishes, and both webhooks answer | VERIFIED |
| Valid create, duplicate person, idempotent replay | VERIFIED |
| Bad or missing secret returns 401 with a request id | VERIFIED |
| Availability: empty day, partly booked, fully booked, adjacent/buffer, past date, outside hours, non-working day | VERIFIED |
| Unknown tool and bad input return 400 | VERIFIED |
| Email down: lead still saved, response says so | VERIFIED |
| Store down: email still sent; availability returns 503 | VERIFIED |
| Request id echoed in header and body, and present in the store log sink | VERIFIED |
| Example payloads pass/fail the schema as declared (own stdlib validator, limited keyword subset) | VERIFIED |
| Test script exits non-zero on failure (wrong secret: exit 1) | VERIFIED |
| Pre-commit hook blocks a fake key, a non-example email and `.env` (built-in patterns) | VERIFIED |
| Workflow JSON hand-generated; Code node bodies pass `node --check` | VERIFIED |
| gitleaks config and the gitleaks CI step | UNVERIFIED (gitleaks not installed here) |
| GitHub Actions workflow | UNVERIFIED (never run) |
| `openapi.yaml` is valid OpenAPI | UNVERIFIED (parsed as YAML only) |
| Daylight-saving transition days | UNVERIFIED |
| Concurrent duplicate requests | UNVERIFIED (known gap) |
| Works with a specific voice provider | UNVERIFIED (none tested) |

## Limitations

* The store is in memory and single-process; a restart loses everything.
* Single n8n node, SQLite, no queue mode, no scaling.
* No retries beyond one; no backoff, queue or dead-letter handling.
* Idempotency and slot checks are not atomic.
* Static shared secret, no rate limiting, localhost only.
* `X-Request-Id` is accepted from the caller if well-formed, so it is not a trust boundary.
* `N8N_BLOCK_ENV_ACCESS_IN_NODE=false` is set so workflows can read config.
* Phone normalisation assumes a default country code (`PHONE_DEFAULT_CC`, +61).

## Layout

`workflows/` n8n JSON (plus a fake Mailpit SMTP credential) · `mock-store/` stdlib Python store · `contracts/` OpenAPI, JSON Schema, examples, validator · `tests/run_tests.sh` · `docs/` · `scripts/` hook.

See [CONTRIBUTING.md](CONTRIBUTING.md) and [SECURITY.md](SECURITY.md). Licence: MIT.
