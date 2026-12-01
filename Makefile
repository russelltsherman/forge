# Local Forgejo test forge. Run `make` for the list of targets.

COMPOSE    ?= docker compose
ADMIN_USER ?= operator

BACKUP_DIR ?= backups
KEEP       ?= 3

.DEFAULT_GOAL := help

.PHONY: help up down reset backup restore ps logs config

help: ## Show this help
	@awk 'BEGIN {FS = ":.*## "} /^[a-zA-Z_.-]+:.*## / {printf "  %-8s %s\n", $$1, $$2}' $(MAKEFILE_LIST)

.env: ## Create .env with generated secrets (never overwrites an existing .env)
	@umask 077; { \
	  echo "FORGEJO_DB_PASSWORD=$$(openssl rand -hex 16)"; \
	  echo "FORGEJO_ADMIN_USER=$(ADMIN_USER)"; \
	  echo "FORGEJO_ADMIN_PASSWORD=$$(openssl rand -hex 16)"; \
	  echo "FORGEJO_RUNNER_SECRET=$$(openssl rand -hex 20)"; \
	} > .env
	@echo "Created .env (admin user: $(ADMIN_USER)). The admin password is in .env."

up: .env ## Start the forge and wait until it is ready
	$(COMPOSE) up -d --wait
	@echo "Forgejo: http://localhost:3000/   SSH: ssh://git@localhost:2222/<owner>/<repo>.git"

down: ## Stop the forge, keeping its data
	$(COMPOSE) down

backup: ## Back up the forge to BACKUP_DIR (default backups/), keep the newest KEEP (default 3)
	@BACKUP_DIR="$(BACKUP_DIR)" KEEP="$(KEEP)" scripts/forge.sh backup

restore: ## Replace ALL forge data with a backup: make restore B=forge-<timestamp>
	@BACKUP_DIR="$(BACKUP_DIR)" KEEP="$(KEEP)" scripts/forge.sh restore "$(B)"

reset: ## Back up, then DELETE all forge data (asks you to type "reset")
	@BACKUP_DIR="$(BACKUP_DIR)" KEEP="$(KEEP)" scripts/forge.sh reset

ps: ## Show service status
	$(COMPOSE) ps -a

logs: ## Follow logs (one service: make logs S=runner)
	$(COMPOSE) logs -f $(S)

config: ## Validate compose.yml and .env
	$(COMPOSE) config --quiet && echo "compose config OK"
