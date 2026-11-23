# CLAUDE.md

Guidance for AI coding agents working in this repository.

## Project

Infrastructure as code for one small server, practiced on local VMs
(Multipass) first and meant to run unchanged on a real VPS later. It deploys
the invoicing-saas app (Spring Boot + PostgreSQL), hardens the server, backs it
up off the server, proves restores work, and monitors it. It's a portfolio
project: the goal is something a reviewer can read and repeat.

## Rules

- **Everything is code.** No manual changes on a VM. If something was done by
  hand to debug, put it into Ansible or remove it before the PR.
- **Idempotent.** Every playbook must report `changed=0` on a second run.
- **No secrets in git.** Use Ansible Vault; the vault password and private
  keys stay out of the repo (see `.gitignore`). Never print secrets in logs or
  docs.
- **Keep it boring.** Prefer standard Ubuntu packages, systemd and Docker
  Compose. No Kubernetes. Add a tool only with a reason in the PR.
- **Same code for VM and VPS.** Host-specific values live in inventory or
  group vars, never inside roles.
- **Docs record decisions.** Each PR explains why, not only what, and updates
  the README when behaviour changes.

## Workflow

- One step = one branch = one PR. Branches: `feat/<name>`, `fix/<name>`,
  `docs/<name>`. Never commit directly to `main` after the initial commit.
- Conventional Commits.
- Write the plan first; the human approves or corrects it before code.
- Ask before pushing, before anything that costs money (real VPS), and before
  destroying VMs that hold data the human cares about.
