.PHONY: demo test down logs reset-env

COMPOSE := docker compose
BASE    := http://127.0.0.1:5679/webhook

# One command: build, start, import credential + workflows via the n8n CLI, publish, wait.
demo:
	@test -f .env || cp .env.example .env
	$(COMPOSE) up -d --build --wait mock-store mailpit
	$(COMPOSE) up -d n8n
	@echo "waiting for n8n to finish its own startup migrations (CLI commands must not race them)..."
	@for i in $$(seq 1 90); do curl -sf http://127.0.0.1:5679/healthz >/dev/null 2>&1 && break; sleep 2; done
	@curl -sf http://127.0.0.1:5679/healthz >/dev/null || { echo "n8n never became healthy"; exit 1; }
	$(COMPOSE) cp workflows/mailpit-smtp-credential.json n8n:/tmp/credential.json
	$(COMPOSE) cp workflows/enquiry-intake.json n8n:/tmp/enquiry-intake.json
	$(COMPOSE) cp workflows/voice-tools.json n8n:/tmp/voice-tools.json
	$(COMPOSE) exec -T n8n n8n import:credentials --input=/tmp/credential.json
	$(COMPOSE) exec -T n8n n8n import:workflow --input=/tmp/enquiry-intake.json
	$(COMPOSE) exec -T n8n n8n import:workflow --input=/tmp/voice-tools.json
	$(COMPOSE) exec -T n8n n8n publish:workflow --id=enquiryIntake0001
	$(COMPOSE) exec -T n8n n8n publish:workflow --id=voiceTools000001
	@echo "restarting n8n so the published workflows are registered..."
	$(COMPOSE) restart n8n
	@for i in $$(seq 1 60); do \
	  a=$$(curl -s -o /dev/null -w '%{http_code}' -X POST $(BASE)/enquiry-intake -H 'Content-Type: application/json' -d '{}'); \
	  b=$$(curl -s -o /dev/null -w '%{http_code}' -X POST $(BASE)/voice-tools -H 'Content-Type: application/json' -d '{}'); \
	  if [ "$$a" = 401 ] && [ "$$b" = 401 ]; then echo "ready: both webhooks answer (401 without secret)"; exit 0; fi; \
	  sleep 2; done; echo "n8n did not become ready"; exit 1

test:
	@sh tests/run_tests.sh

down:
	$(COMPOSE) down -v

logs:
	$(COMPOSE) logs --no-color --tail=200
