.DEFAULT_GOAL := help
ANSIBLE := cd ansible &&

# Versions to deploy: from the last `make build`, unless given on the command
# line (make deploy APP_VERSION=<sha> WEB_VERSION=<sha> to roll back).
-include build/latest.env
DEPLOY_VARS := -e app_version=$(APP_VERSION) -e web_version=$(WEB_VERSION)

help: ## Show the available commands
	@grep -hE '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  make %-17s %s\n", $$1, $$2}'

up: ## Create (or start) the lab VMs and write the inventory
	vm/up.sh

inventory: ## Rewrite the Ansible inventory from the running VMs
	vm/inventory.sh

vault: ## Create the vault password and lab secrets (adds only missing ones)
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

backup-setup: vault ## Set up backups: restic on the app server, SFTP target on the backup server
	$(ANSIBLE) ansible-playbook backup.yml

backup: ## Run a backup now and list the snapshots
	@vm/ssh.sh sfs-app 'sudo systemctl start backup.service; sudo journalctl -u backup.service -n 6 --no-pager -o cat; sudo restic-stack snapshots --compact'

backup-status: ## Show the snapshots, the timers and the root-only copies
	@vm/ssh.sh sfs-app 'sudo restic-stack snapshots --compact; systemctl list-timers backup.timer --no-pager'
	@vm/ssh.sh sfs-backup 'sudo ls -1 /var/lib/backup-snapshots; systemctl list-timers backup-snapshot.timer --no-pager'

restore: ## Restore the latest backup (or SNAPSHOT=<id>) into the app server (asks first)
	@read -p "Replace the app server's databases and n8n data with snapshot $(or $(SNAPSHOT),latest)? [y/N] " a && [ "$$a" = y ]
	@vm/ssh.sh sfs-app 'sudo backup-restore $(or $(SNAPSHOT),latest)'

drill: ## Restore drill: back up, destroy sfs-app, rebuild, restore, verify, log the times
	scripts/drill.sh

monitoring-setup: vault ## node_exporter everywhere; Prometheus, Alertmanager, Grafana on the backup server
	$(ANSIBLE) ansible-playbook monitoring.yml

monitoring: ## Open Grafana (:3000), Prometheus (:9090), Alertmanager (:9093) on localhost (Ctrl-C to close)
	@echo "Grafana http://localhost:3000 (admin / make grafana-password)  Prometheus http://localhost:9090  Alertmanager http://localhost:9093"
	@SSH_OPTS='-N -L 3000:127.0.0.1:3000 -L 9090:127.0.0.1:9090 -L 9093:127.0.0.1:9093' vm/ssh.sh sfs-backup

grafana-password: ## Print the Grafana admin password
	@cd ansible && ansible-vault view group_vars/backup/vault.yml | awk -F'"' '/vault_grafana_admin_password/ {print $$2}'

alerts: ## List the alerts that are firing now
	@vm/ssh.sh sfs-backup 'amtool --alertmanager.url=http://127.0.0.1:9093 alert query' 

alert-test: ## Stop the app, wait for AppDown to fire, start it, wait for it to clear
	scripts/alert-test.sh

urls: ## Print the lab URLs
	@cd ansible && ansible app -m debug -a "msg=https://{{ app_domain }}|https://{{ n8n_domain }}" 2>/dev/null | grep -o 'https://[^|"]*'

ssh: ## SSH into a VM as deploy: make ssh HOST=sfs-app
	@vm/ssh.sh $(HOST)

status: ## List the lab VMs
	multipass list

stop: ## Stop the lab VMs (keeps their disks)
	multipass stop $$(awk '!/^#/ && NF {print $$1}' vm/hosts.conf)

destroy: ## Delete the lab VMs and their disks, or one: HOST=sfs-app (asks first)
	@read -p "Delete $(or $(HOST),all lab VMs) and its data? [y/N] " a && [ "$$a" = y ]
	vm/destroy.sh $(HOST)

.PHONY: help up inventory vault vault-edit ping harden check build deploy backup-setup backup backup-status restore drill monitoring-setup monitoring grafana-password alerts alert-test urls ssh status stop destroy
