# =============================================================================
# Dados - operações locais padronizadas
# =============================================================================
# O Makefile NÃO exige .env: se as variáveis já estiverem exportadas no shell,
# elas são usadas. Quando .env existir, o Compose o carrega automaticamente via
# --env-file (comportamento padrão do Docker Compose).
#
# Para validar o contrato sem depender do .env local:
#   make config ENV_FILE=.env.example
#   make prod-check
# =============================================================================
SHELL := /bin/bash

COMPOSE_PROJECT_NAME ?= dados
COMPOSE ?= docker compose -p $(COMPOSE_PROJECT_NAME)
ENV_FILE ?= .env
ENV_FLAG := $(if $(wildcard $(ENV_FILE)),--env-file $(ENV_FILE),)

BASE  := $(COMPOSE) $(ENV_FLAG) -f docker-compose.yml
LOCAL := $(BASE) -f docker-compose.local.yml
TEST  := docker compose -p $(COMPOSE_PROJECT_NAME)-test -f docker-compose.test.yml

PROD_CHECK_ENV_FILE ?= .env.example
RESTORE_ARGS ?=

.PHONY: help up up-local down down-local build ps logs migrate seed test config \
        config-test prod-check health shell db-check backup-db restore-db

help:
	@echo "Alvos disponíveis:"
	@echo "  make up            Sobe a stack única (sem publicar portas)"
	@echo "  make up-local      Sobe com a porta web em loopback (overlay local)"
	@echo "  make down          Derruba a stack única"
	@echo "  make down-local    Derruba a stack com overlay local"
	@echo "  make build         Constrói a imagem da aplicação"
	@echo "  make ps            Status dos serviços"
	@echo "  make logs          Logs (stdout/stderr) dos serviços"
	@echo "  make migrate       Aplica migrations (somente no serviço app)"
	@echo "  make seed          Roda seeders em dev/homolog (nunca em prod)"
	@echo "  make test          Executa a suíte isolada (docker-compose.test.yml)"
	@echo "  make config        Valida docker-compose.yml"
	@echo "  make config-test   Valida docker-compose.test.yml"
	@echo "  make prod-check    Valida o contrato de deploy (ENV_FILE=.env.example)"
	@echo "  make health        Valida o healthcheck HTTP no serviço web"
	@echo "  make shell         Shell no serviço app"
	@echo "  make db-check      Valida conexão com o banco externo"
	@echo "  make backup-db     Executa scripts/backup-db.sh"
	@echo "  make restore-db    Executa scripts/restore-db.sh (FILE=... obrigatório)"

up:
	$(BASE) up -d --build

up-local:
	$(LOCAL) up -d --build

down:
	$(BASE) down --remove-orphans

down-local:
	$(LOCAL) down --remove-orphans

build:
	$(BASE) build

ps:
	$(BASE) ps

logs:
	$(BASE) logs -f --tail=200

migrate:
	$(BASE) exec -T app php artisan migrate --force

seed:
	@$(BASE) exec -T app sh -c 'case "$$APP_ENV" in dev|homolog) php artisan db:seed --force ;; *) echo "seed permitido apenas em dev/homolog (APP_ENV=$$APP_ENV)."; exit 1 ;; esac'

test:
	$(TEST) run --rm --build app

config:
	$(BASE) config

config-test:
	$(TEST) config

prod-check:
	ENV_FILE=$(PROD_CHECK_ENV_FILE) scripts/prod-check.sh

health:
	$(BASE) exec -T web scripts/healthcheck.sh

shell:
	$(BASE) exec app sh

db-check:
	$(BASE) exec -T app scripts/wait-for-db.sh

backup-db:
	$(BASE) exec -T app scripts/backup-db.sh

restore-db:
	@if [ -z "$(FILE)" ]; then echo "Uso: make restore-db FILE=backups/arquivo.sql.gz [RESTORE_ARGS=--confirm-prod]"; exit 2; fi
	$(BASE) exec app scripts/restore-db.sh $(RESTORE_ARGS) "$(FILE)"
