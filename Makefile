.DEFAULT_GOAL := help
ANSIBLE := cd ansible &&

help: ## Show the available commands
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  make %-10s %s\n", $$1, $$2}'

up: ## Create (or start) the lab VMs and write the inventory
	vm/up.sh

inventory: ## Rewrite the Ansible inventory from the running VMs
	vm/inventory.sh

ping: ## Check Ansible can reach every VM as the deploy user
	$(ANSIBLE) ansible all -m ping

harden: ## Apply base setup and hardening to every VM (safe to re-run)
	$(ANSIBLE) ansible-playbook site.yml

check: ## Dry run: show what harden would change, change nothing
	$(ANSIBLE) ansible-playbook site.yml --check --diff

ssh: ## SSH into a VM as deploy: make ssh HOST=sfs-app
	@vm/ssh.sh $(HOST)

status: ## List the lab VMs
	multipass list

stop: ## Stop the lab VMs (keeps their disks)
	multipass stop $$(awk '!/^#/ && NF {print $$1}' vm/hosts.conf)

destroy: ## Delete the lab VMs and their disks (asks first)
	@read -p "Delete all lab VMs and their data? [y/N] " a && [ "$$a" = y ]
	vm/destroy.sh

.PHONY: help up inventory ping harden check ssh status stop destroy
