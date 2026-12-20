# Availability engine

Implemented as the `Availability Engine` Code node in `workflows/voice-tools.json`. It serves both `check_availability` and the slot check inside `create_job`.

## Configuration (environment, never hard-coded)

| Variable | Meaning | Default in `.env.example` |
|---|---|---|
| `BUSINESS_TZ` | IANA timezone for working hours | `Australia/Sydney` |
| `WORK_START`, `WORK_END` | Working window, local `HH:MM` | `09:00`, `17:00` |
| `WORK_DAYS` | ISO weekdays, Mon=1 to Sun=7 | `1,2,3,4,5` |
| `SLOT_MINUTES` | Length of one job | `60` |
| `SLOT_STEP_MINUTES` | Gap between candidate start times | `30` |
| `BUFFER_MINUTES` | Travel/changeover gap required between jobs | `15` |
| `MAX_DAYS_AHEAD` | Booking window | `90` |

If any value is missing or malformed the engine returns `500 config_error` instead of guessing.

## Algorithm

1. **Load** all jobs from the store (`GET /jobs`). If the store is unreachable, fail closed with `503 store_unavailable`. Offering slots from an unknown calendar would risk double-booking.
2. **Validate the date.** `YYYY-MM-DD`, a real calendar date (`2030-02-31` is rejected), not before today in `BUSINESS_TZ`, not more than `MAX_DAYS_AHEAD` days out.
3. **Generate candidates.** For a working day, start times run from `WORK_START` every `SLOT_STEP_MINUTES` while `start + SLOT_MINUTES <= WORK_END`. Each local wall-clock time is converted to an instant using the timezone's offset on that date, so daylight-saving days are handled by the `Intl` timezone data and not by a fixed offset.
4. **Drop the past.** Candidates at or before "now" are removed (matters for today).
5. **Drop clashes.** A candidate `[s, e)` clashes with a booked job `[bs, be)` when `s < be + buffer` and `bs < e + buffer`. Intervals are half-open, so there is no ambiguity about the shared instant of two touching jobs.
6. **Report.** Slots are returned as ISO 8601 with offset. An empty list comes with a `reason`: `non_working_day`, `day_over` (every slot is already in the past) or `fully_booked`.

## Cases

| Case | Result |
|---|---|
| Empty working day | every grid slot offered |
| Partly booked | booked slot and slots inside the buffer removed |
| Overlap | `create_job` returns `409 slot_unavailable` with up to 3 alternatives |
| Back-to-back (no gap) | refused, the buffer is mandatory. The earliest legal start is `end + buffer`, rounded up to the grid |
| Fully booked | `200`, `slots: []`, `reason: fully_booked` |
| Past date or past time | `400 past_date` |
| Non-working day or outside hours | `400 outside_hours` (create) or empty list with `non_working_day` (check) |
| Start not on the grid | `400 misaligned_start` |
| Invalid input | `400 validation_failed` with a `details` list |

## Limits

* The check and the later write are not atomic. Two simultaneous `create_job` calls for the same slot can both pass the check. The mock store does not enforce uniqueness. A real deployment needs a unique constraint or a lock in the store. See the README limitations.
* Only the stored `start`/`end` of jobs block time. Jobs without them (for example `enquiry-intake` leads) block nothing.
* The DST handling comes from the Node `Intl` timezone database inside n8n. It has not been tested here on an actual DST transition date (UNVERIFIED).
* One slot length for all jobs. No per-job-type durations, no multiple workers.
