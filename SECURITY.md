# Security

This is a local demo and reference, not a hardened product.

* The shared secret `X-Webhook-Secret` is compared in constant time, but it is a single static secret with no rotation and no rate limiting.
* All ports bind to 127.0.0.1. Do not expose the stack to a network as-is.
* The credentials in the repo are fake placeholders (`.env.example`, `workflows/mailpit-smtp-credential.json`). Set your own values in `.env`, which is git-ignored.
* The mock store has no authentication and keeps data in memory.
* `N8N_BLOCK_ENV_ACCESS_IN_NODE=false` lets workflow code read environment variables. Acceptable for a demo, review it before production.

Found a problem? Open a GitHub issue, without secrets or personal data in it.
