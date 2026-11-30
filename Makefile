.DEFAULT_GOAL := help
ANSIBLE := cd ansible &&

# Versions to deploy: from the last `make build`, unless given on the command
# line (make deploy APP_VERSION=<sha> WEB_VERSION=<sha> to roll back).
-include build/latest.env
DEPLOY_VARS := -e app_version=$(APP_VERSION) -e web_version=$(WEB_VERSION)

help: ## Show the available commands
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  make %-11s %s\n", $$1, $$2}'

up: ## Create (or start) the lab VMs and write the inventory
	vm/up.sh

inventory: ## Rewrite the Ansible inventory from the running VMs
	vm/inventory.sh

vault: ## Create the vault password and lab secrets (once; no-op after)
	@scripts/vault-init.sh

vault-edit: ## Edit the encrypted secrets
	$(ANSIBLE) ansible-vault edit group_vars/app/vault.yml

ping: vault ## Check Ansible can reach every VM as the deploy user
	$(ANSIBLE) ansible all -m ping

harden: vault ## Apply base setup and hardening to every VM (safe to re-run)
	$(ANSIBLE) ansible-playbook site.yml

check: vault ## Dry run: show what harden would change, change nothing
	$(ANSIBLE) ansible-playbook site.yml --check --diff

build: ## Build the backend image and frontend from ../invoicing-saas(-web)
	scripts/build.sh

deploy: vault ## Deploy the app stack (last build, or APP_VERSION/WEB_VERSION)
	$(ANSIBLE) ansible-playbook deploy.yml $(DEPLOY_VARS)

urls: ## Print the lab URLs
	@cd ansible && ansible app -m debug -a "msg=https://{{ app_domain }}|https://{{ n8n_domain }}" 2>/dev/null | grep -o 'https://[^|"]*'

ssh: ## SSH into a VM as deploy: make ssh HOST=sfs-app
	@vm/ssh.sh $(HOST)

status: ## List the lab VMs
	multipass list

stop: ## Stop the lab VMs (keeps their disks)
	multipass stop $$(awk '!/^#/ && NF {print $$1}' vm/hosts.conf)

destroy: ## Delete the lab VMs and their disks (asks first)
	@read -p "Delete all lab VMs and their data? [y/N] " a && [ "$$a" = y ]
	vm/destroy.sh

.PHONY: help up inventory vault vault-edit ping harden check build deploy urls ssh status stop destroy
