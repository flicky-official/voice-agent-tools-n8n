#!/bin/sh
# End-to-end tests against the running demo stack (make demo first).
# Prints PASS/FAIL per case, exits non-zero if any case fails.
# WEBHOOK_SECRET defaults to the placeholder in .env.example (the demo default).
cd "$(dirname "$0")/.." || exit 1
SECRET="${WEBHOOK_SECRET:-demo-webhook-secret-change-me}"
BASE=http://127.0.0.1:5679/webhook
STORE=http://127.0.0.1:3200
MAIL=http://127.0.0.1:8126/api/v1/messages
TZN=Australia/Sydney
FAILS=0
CODE=""

pass() { echo "PASS  $1"; }
fail() { echo "FAIL  $1  (expected: $2, actual: $3)"; FAILS=$((FAILS + 1)); }
check() { [ "$2" = "$3" ] && pass "$1" || fail "$1" "$2" "$3"; }

# post PATH BODY [extra curl args...] -> CODE, /tmp/vat_body.json, /tmp/vat_hdr.txt
post() {
  p="$1"; b="$2"; shift 2
  CODE=$(curl -s -o /tmp/vat_body.json -D /tmp/vat_hdr.txt -w '%{http_code}' -X POST "$BASE/$p" \
    -H 'Content-Type: application/json' "$@" -d "$b")
}
authpost() { p="$1"; b="$2"; shift 2; post "$p" "$b" -H "X-Webhook-Secret: $SECRET" "$@"; }
field() { jq -r "$1" /tmp/vat_body.json 2>/dev/null; }
count_people() { curl -s "$STORE/people" | jq '.data | length'; }
count_jobs() { curl -s "$STORE/jobs" | jq '.data | length'; }
count_mail() { curl -s "$MAIL" | jq '.total'; }
reset() { curl -s -X POST "$STORE/reset" >/dev/null; curl -s -X DELETE "$MAIL" >/dev/null; }
wait_store() { for i in $(seq 1 30); do curl -sf "$STORE/health" >/dev/null && return 0; sleep 1; done; return 1; }
wait_mail() { for i in $(seq 1 30); do curl -sf "$MAIL" >/dev/null && return 0; sleep 1; done; return 1; }

# Dates are computed relative to today so the tests never go stale.
monday() { date -d "next monday +$1 days" +%F; }
D1=$(monday 14); D2=$(date -d "$D1 +1 day" +%F); D3=$(date -d "$D1 +2 days" +%F)
PAST=$(TZ=$TZN date -d 'yesterday' +%F)
stamp() { TZ=$TZN date -d "$1 $2" +%Y-%m-%dT%H:%M:%S%:z; }
job() { # date time key email -> create_job body
  printf '{"tool":"create_job","idempotency_key":"%s","args":{"name":"Test Person","email":"%s","phone":"0412345678","description":"Test job","start":"%s"}}' \
    "$3" "$4" "$(stamp "$1" "$2")"
}
avail() { printf '{"tool":"check_availability","args":{"date":"%s"}}' "$1"; }

echo "== contract: example payloads vs schema"
python3 contracts/validate.py contracts/voice-payload.schema.json valid contracts/examples/valid-*.json > /tmp/vat_c1.txt 2>&1; c1=$?
python3 contracts/validate.py contracts/voice-payload.schema.json invalid contracts/examples/invalid-*.json > /tmp/vat_c2.txt 2>&1; c2=$?
check "schema accepts valid examples" 0 "$c1"
check "schema rejects invalid examples" 0 "$c2"

echo "== preflight"
curl -sf "$STORE/health" >/dev/null || { echo "FAIL  mock store not reachable; run make demo first"; exit 1; }
curl -sf "$MAIL" >/dev/null || { echo "FAIL  mailpit not reachable; run make demo first"; exit 1; }
reset

echo "== create_job (voice-tools)"
authpost voice-tools "$(job "$D1" 09:00 test-valid-1 pat@example.com)" -H 'X-Request-Id: test-rid-1'
check "valid create: status 201" 201 "$CODE"
check "valid create: ok=true" true "$(field .ok)"
check "valid create: X-Request-Id header echoed" test-rid-1 "$(grep -i '^x-request-id:' /tmp/vat_hdr.txt | tr -d '\r' | awk '{print $2}')"
check "valid create: requestId in body" test-rid-1 "$(field .requestId)"
check "valid create: 1 job stored" 1 "$(count_jobs)"
sleep 1
check "valid create: request id is in the log sink" 1 "$(docker compose logs --no-color mock-store 2>/dev/null | grep -c '^.*LOG .*"requestId": "test-rid-1"' | awk '{print ($1 >= 1) ? 1 : 0}')"

authpost voice-tools "$(job "$D1" 11:00 test-valid-2 pat@example.com)"
check "duplicate person: second job accepted" 201 "$CODE"
check "duplicate person: still 1 person" 1 "$(count_people)"
check "duplicate person: 2 jobs" 2 "$(count_jobs)"
check "generated request id present" true "$(field '.requestId | startswith("req_")')"

authpost voice-tools "$(job "$D1" 09:00 test-valid-1 pat@example.com)"
check "idempotent replay: status 200" 200 "$CODE"
check "idempotent replay: replayed=true" true "$(field .replayed)"
check "idempotent replay: still 2 jobs" 2 "$(count_jobs)"

echo "== auth"
post voice-tools "$(avail "$D1")" -H 'X-Webhook-Secret: wrong-secret'
check "bad secret: status 401" 401 "$CODE"
check "bad secret: still returns requestId" true "$(field '.requestId | length > 0')"
post voice-tools "$(avail "$D1")"
check "missing secret: status 401" 401 "$CODE"
post enquiry-intake '{}' -H 'X-Webhook-Secret: wrong-secret'
check "enquiry-intake bad secret: status 401" 401 "$CODE"

echo "== availability engine"
authpost voice-tools "$(avail "$D2")"
check "empty day: status 200" 200 "$CODE"
check "empty day: first slot 09:00" "$(stamp "$D2" 09:00)" "$(field '.slots[0].start')"
check "empty day: last slot 16:00" "$(stamp "$D2" 16:00)" "$(field '.slots[-1].start')"
check "empty day: 15 candidate slots (30 min step, 60 min slot)" 15 "$(field '.slots | length')"

authpost voice-tools "$(avail "$D1")"
check "partly booked: status 200" 200 "$CODE"
check "partly booked: 09:00 gone (booked)" false "$(field "[.slots[].start] | any(. == \"$(stamp "$D1" 09:00)\")")"
check "partly booked: 10:00 gone (inside buffer of 09:00 job)" false "$(field "[.slots[].start] | any(. == \"$(stamp "$D1" 10:00)\")")"
check "partly booked: 12:00 gone (inside buffer of 11:00 job)" false "$(field "[.slots[].start] | any(. == \"$(stamp "$D1" 12:00)\")")"
check "partly booked: 12:30 offered" true "$(field "[.slots[].start] | any(. == \"$(stamp "$D1" 12:30)\")")"

authpost voice-tools "$(job "$D1" 10:00 test-clash x@example.com)"
check "overlap/buffer clash on create: status 409" 409 "$CODE"
check "overlap/buffer clash: error slot_unavailable" slot_unavailable "$(field .error)"
check "overlap/buffer clash: alternatives offered" true "$(field '.alternatives | length > 0')"

authpost voice-tools "$(job "$D2" 09:00 test-adj-1 adj@example.com)"
check "adjacent: first booking 09:00" 201 "$CODE"
authpost voice-tools "$(job "$D2" 10:00 test-adj-2 adj@example.com)"
check "adjacent: back-to-back 10:00 refused (buffer)" 409 "$CODE"
authpost voice-tools "$(job "$D2" 10:30 test-adj-3 adj@example.com)"
check "adjacent: earliest legal start 10:30 accepted" 201 "$CODE"

for t in 09:00 10:30 12:00 13:30 15:00; do
  authpost voice-tools "$(job "$D3" "$t" "test-full-$t" full@example.com)"
done
authpost voice-tools "$(avail "$D3")"
check "fully booked: status 200" 200 "$CODE"
check "fully booked: no slots" 0 "$(field '.slots | length')"
check "fully booked: reason" fully_booked "$(field .reason)"

authpost voice-tools "$(avail "$PAST")"
check "past date (check): status 400" 400 "$CODE"
check "past date (check): error" past_date "$(field .error)"
authpost voice-tools "$(job "$PAST" 09:00 test-past p@example.com)"
check "past date (create): status 400" 400 "$CODE"

echo "== bad input and routing"
authpost voice-tools '{"tool":"delete_everything","args":{}}'
check "unknown tool: status 400" 400 "$CODE"
check "unknown tool: error" unknown_tool "$(field .error)"
authpost voice-tools '{"tool":"check_availability","args":{"date":"07/01/2030"}}'
check "bad input (bad date format): 400" 400 "$CODE"
authpost voice-tools '{"tool":"check_availability","args":{"date":"2030-02-31"}}'
check "bad input (impossible date): 400" 400 "$CODE"
authpost voice-tools '{"tool":"create_job","args":{"name":"","email":"not-an-email","description":"","start":"nope"}}'
check "bad input (create_job fields): 400" 400 "$CODE"
check "bad input: details listed" true "$(field '.details | length >= 3')"
authpost voice-tools '{"tool":"create_job"}'
check "bad input (missing args): 400" 400 "$CODE"
authpost voice-tools '[1,2,3]'
check "bad input (array body): 400" 400 "$CODE"
authpost voice-tools "$(job "$D1" 09:00 'bad key!' x@example.com)"
check "bad idempotency key: 400" 400 "$CODE"
authpost voice-tools "$(job "$D1" 08:00 test-early x@example.com)"
check "outside working hours: 400" 400 "$CODE"
authpost voice-tools "$(job "$(date -d "$D1 +5 days" +%F)" 09:00 test-sat x@example.com)"
check "non-working day (Saturday): 400" 400 "$CODE"

echo "== enquiry-intake"
reset
ENQ='{"firstName":"Sam","lastName":"Sample","email":"sam@example.com","phone":"0412 345 678","message":"Need a quote for a small job","suburb":"Exampleville"}'
authpost enquiry-intake "$ENQ" -H 'Idempotency-Key: enq-1' -H 'X-Request-Id: enq-rid-1'
check "enquiry valid: status 200" 200 "$CODE"
check "enquiry valid: emailSent" true "$(field .emailSent)"
check "enquiry valid: saved" true "$(field .saved)"
check "enquiry valid: requestId echoed" enq-rid-1 "$(grep -i '^x-request-id:' /tmp/vat_hdr.txt | tr -d '\r' | awk '{print $2}')"
check "enquiry valid: 1 email in Mailpit" 1 "$(count_mail)"
check "enquiry valid: 1 person, 1 job" "1 1" "$(count_people) $(count_jobs)"
check "enquiry valid: phone normalised to +61" "+61412345678" "$(curl -s "$STORE/people" | jq -r '.data[0].phone')"

authpost enquiry-intake "$ENQ" -H 'Idempotency-Key: enq-1'
check "enquiry replay: status 200" 200 "$CODE"
check "enquiry replay: replayed=true" true "$(field .replayed)"
check "enquiry replay: no second job" 1 "$(count_jobs)"
check "enquiry replay: no second email" 1 "$(count_mail)"

authpost enquiry-intake "$ENQ" -H 'Idempotency-Key: enq-2'
check "enquiry duplicate person: status 200" 200 "$CODE"
check "enquiry duplicate person: still 1 person" 1 "$(count_people)"
check "enquiry duplicate person: 2 jobs" 2 "$(count_jobs)"

authpost enquiry-intake '{"firstName":"Sam","email":"nope","message":"hi"}'
check "enquiry bad email: status 400" 400 "$CODE"
authpost enquiry-intake '{"firstName":"Sam","email":"sam@example.com","message":"hi","phone":"12"}'
check "enquiry bad phone: status 400" 400 "$CODE"
check "enquiry rejected input: nothing new saved" 2 "$(count_jobs)"

echo "== failure: email service down (lead must still be saved)"
reset
docker compose stop mailpit >/dev/null 2>&1
authpost enquiry-intake "$ENQ" -H 'Idempotency-Key: enq-mail-down'
check "email down: status 200" 200 "$CODE"
check "email down: emailSent=false" false "$(field .emailSent)"
check "email down: saved=true" true "$(field .saved)"
check "email down: lead is in the store" 1 "$(count_jobs)"
docker compose start mailpit >/dev/null 2>&1
wait_mail || echo "WARN mailpit did not come back"

echo "== failure: store down (email must still be sent)"
reset
docker compose stop mock-store >/dev/null 2>&1
authpost enquiry-intake "$ENQ" -H 'Idempotency-Key: enq-store-down'
CODE_STORE_DOWN="$CODE"; SAVED=$(field .saved); SENT=$(field .emailSent)
docker compose start mock-store >/dev/null 2>&1
wait_store || echo "WARN store did not come back"
check "store down: status 200" 200 "$CODE_STORE_DOWN"
check "store down: emailSent=true" true "$SENT"
check "store down: saved=false (reported honestly)" false "$SAVED"
check "store down: email arrived in Mailpit" 1 "$(count_mail)"

echo "== failure: store down on voice-tools"
docker compose stop mock-store >/dev/null 2>&1
authpost voice-tools "$(avail "$D2")"
C_AV="$CODE"
docker compose start mock-store >/dev/null 2>&1
wait_store || echo "WARN store did not come back"
check "voice-tools store down: availability fails closed (503)" 503 "$C_AV"

echo
if [ "$FAILS" -eq 0 ]; then echo "ALL PASSED"; exit 0; else echo "$FAILS FAILED"; exit 1; fi
