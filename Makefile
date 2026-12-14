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
	@echo "make secrets   - Scan repository and git history with gitleaks"
	@echo "make hooks     - Install gitleaks pre-commit hook"
	@echo "make syntax    - Check playbook syntax"
	@echo "make list      - List all tasks"
	@echo "make explain   - Show hosts and mapped variables"
	@echo "make bootstrap - Run the bootstrap script"

EXTRA_ARGS ?= --ask-become-pass

bootstrap:
	chmod +x bootstrap.sh
	./bootstrap.sh

secrets:
	@command -v gitleaks >/dev/null 2>&1 || { echo "❌ gitleaks not installed (run genesis minimal or install gitleaks)"; exit 1; }
	gitleaks detect --source . --redact --no-banner

hooks:
	@mkdir -p .git/hooks
	@printf '%s\n' '#!/bin/sh' 'command -v gitleaks >/dev/null 2>&1 || exit 0' 'exec gitleaks protect --staged --redact --no-banner' > .git/hooks/pre-commit
	@chmod +x .git/hooks/pre-commit
	@echo "✅ gitleaks pre-commit hook installed"

run:
	cd ansible && ansible-playbook -i $(INVENTORY) $(PLAYBOOK_FILES) $(EXTRA_ARGS)

check: secrets
	cd ansible && ansible-playbook -i $(INVENTORY) $(PLAYBOOK_FILES) --check $(EXTRA_ARGS)

syntax:
	cd ansible && ansible-playbook -i $(INVENTORY) $(PLAYBOOK_FILES) --syntax-check

list:
	cd ansible && ansible-playbook -i $(INVENTORY) $(PLAYBOOK_FILES) --list-tasks

explain:
	cd ansible && ansible-inventory --list -y
