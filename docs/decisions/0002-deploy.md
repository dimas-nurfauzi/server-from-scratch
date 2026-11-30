# 0002: How the app stack is deployed

Status: accepted (PR 3)

## Context

The server runs invoicing-saas (Spring Boot + PostgreSQL + a React frontend),
n8n for workflow automation, and a local LLM (Ollama) so business data never
has to leave the server. One person runs all of it, so it has to stay simple
and every deploy has to be repeatable and reversible.

## Decisions

1. **Docker Compose on one host.** One `compose.yml` with Postgres, the app,
   n8n, Ollama and Caddy. No Kubernetes: one server doesn't need an
   orchestrator.
2. **Docker from Ubuntu's archive** (`docker.io`, `docker-compose-v2`), so
   security fixes arrive through `unattended-upgrades` like everything else.
   Container logs are capped at 3 × 10 MB.
3. **Images built on the laptop from `git archive HEAD`,** shipped with
   `docker save` and loaded by Ansible, tagged by git SHA. Only committed code
   is deployed, an image is shipped only if the server doesn't have that tag
   yet, and rolling back is deploying an older SHA.
4. **The frontend is static files served by Caddy,** on the same domain as the
   API (`/api/*` is proxied). Same origin, so no CORS. Each version gets its
   own folder and a `current` symlink.
5. **Only Caddy publishes ports (80/443).** Published container ports bypass
   ufw (Docker adds its own iptables rules ahead of ufw's; verified in the
   lab with a throwaway container on port 9999). Postgres, the app, n8n and
   Ollama are reachable only on the internal Compose network.
6. **Caddy never proxies actuator.** Public probes are `/livez` and
   `/readyz` on the app's main port. Since the app's fix for exposed metrics
   (actuator moved to management port 8081, never published), `/actuator*`
   is still refused at the proxy as a second layer, e.g. after a rollback to
   an older app version.
7. **One Postgres, one database and one login per service** (`invoicing`,
   `n8n`), created by an init script on first start. One thing to back up,
   but the app can't read n8n's data or the other way round.
8. **Secrets in Ansible Vault,** rendered to a root-only `.env` (0600) that
   Compose reads. `compose.yml` itself has no secrets.
9. **Local LLM: Ollama with `qwen2.5:3b`,** internal only, model pulled
   once into a volume. Started with `qwen2.5:1.5b`; switched to `qwen2.5:3b`
   after the evaluation in invoicing-saas (`docs/ai-evaluation.md`): 93% of
   fields right vs 87%, every draft valid. It fits the 5 GB VM on CPU, and
   the model name is a variable.
10. **Image versions are pinned** (`postgres:17.12-alpine`,
    `caddy:2.11.9-alpine`, `n8nio/n8n:2.49.5`, `ollama/ollama:0.40.18`).
    Updates are deliberate changes, never `latest`.

## Alternatives we rejected

- **Container registry (GHCR) for the lab.** It is the production path (CI
  builds and pushes, the server pulls), but it needs changes to the app's CI
  and a pull token on the server. Kept for when there's a real server.
- **Building on the server.** A Maven build in a 5 GB VM is slow and competes
  with the running app for memory.
- **A Node container for the frontend.** Nothing to run: it's static files.
- **Docker's own apt repository.** Newer versions, but a second source of
  packages to keep patched.
- **SQLite for n8n.** Fine for one user, but then there are two things to back
  up and a file that can't be safely copied while n8n runs.

## Lab vs production

| | Lab | Production |
|---|---|---|
| Domain | `<ip>.sslip.io` | the company's domain |
| TLS | Caddy's internal CA (`tls_internal: true`), browser warning | Let's Encrypt (`tls_internal: false`), automatic |
| Secrets | generated per machine, vault file git-ignored | encrypted vault committed, password in a password manager |
| Images | `docker save` from the laptop | CI → registry → `docker pull` |
| Postgres | container on the same host | managed Postgres (backups and point-in-time recovery by the provider) |

## Measured in the lab

- Build from scratch: about 8 minutes (Maven dependencies); later builds reuse
  Docker's cache.
- Memory on the 5 GB VM: Ollama 1.4 GB (model loaded), n8n 400 MB, app
  365 MB, Postgres 90 MB, Caddy 16 MB.
- `qwen2.5:1.5b` on 4 vCPUs: about 39 tokens/s, 2.5 s for a short extraction.
  First test already showed a wrong value ("@1,5jt" read as 15,000,000),
  which is what the evaluation in package A is for.
- `qwen2.5:3b` after the switch: about 6 s per draft (20 s for the first,
  which loads the model), Ollama using 2.2 GB of its 2.5 GB limit.
