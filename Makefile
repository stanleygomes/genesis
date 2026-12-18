.PHONY: run check syntax explain help secrets hooks

# Variables
CONFIG ?= desktop
PLAYBOOKS_DIR = playbooks
PLAYBOOK_FILES = $(foreach cfg,$(CONFIG),$(PLAYBOOKS_DIR)/$(cfg).yml)
INVENTORY = inventory

help:
	@echo "Genesis Workstation Makefile"
	@echo "---------------------------"
	@echo "make run       - Run the playbook (default: CONFIG=desktop)"
	@echo "                 Usage: make run CONFIG=\"bash desktop\""
	@echo "make check     - Scan secrets (gitleaks) and run Ansible in dry-run mode"
	@echo "make secrets   - Scan git history with gitleaks (repo + private rules)"
	@echo "make hooks     - Turn on gitleaks pre-commit/pre-push hooks"
	@echo "make syntax    - Check playbook syntax"
	@echo "make list      - List all tasks"
	@echo "make explain   - Show hosts and mapped variables"
	@echo "make bootstrap - Run the bootstrap script"

EXTRA_ARGS ?= --ask-become-pass

bootstrap:
	chmod +x bootstrap.sh
	./bootstrap.sh

secrets:
	@.githooks/scan.sh

hooks:
	@git config core.hooksPath .githooks
	@rm -f .git/hooks/pre-commit
	@echo "✅ gitleaks hooks on (pre-commit + pre-push from .githooks)"

run: hooks
	cd ansible && ansible-playbook -i $(INVENTORY) $(PLAYBOOK_FILES) $(EXTRA_ARGS)

check: hooks secrets
	cd ansible && ansible-playbook -i $(INVENTORY) $(PLAYBOOK_FILES) --check $(EXTRA_ARGS)

syntax:
	cd ansible && ansible-playbook -i $(INVENTORY) $(PLAYBOOK_FILES) --syntax-check

list:
	cd ansible && ansible-playbook -i $(INVENTORY) $(PLAYBOOK_FILES) --list-tasks

explain:
	cd ansible && ansible-inventory --list -y
