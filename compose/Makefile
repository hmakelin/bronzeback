SHELL := /bin/bash

COMPOSE ?= docker compose
COMPOSE_FILE ?= $(CURDIR)/docker-compose.yaml
SERVICES := $(shell awk 'BEGIN { in_services = 0 } /^services:/ { in_services = 1; next } in_services && /^[[:alnum:]_-]+:/ { exit } in_services && /^  [A-Za-z0-9][A-Za-z0-9_.-]*:$$/ { name = $$1; sub(/:$$/, "", name); print name }' "$(COMPOSE_FILE)")
DAEMON_SERVICES := $(filter-out download-maps matchanything-ckpt-download matchanything-model-prepare matchanything-onnx-export,$(SERVICES))

.PHONY: all list config build pull up down restart ps logs clean

all: build

list:
	@printf '%s\n' $(SERVICES)

config:
	@$(COMPOSE) -f "$(COMPOSE_FILE)" config

build:
	@$(COMPOSE) -f "$(COMPOSE_FILE)" build $(SERVICES)

pull:
	@$(COMPOSE) -f "$(COMPOSE_FILE)" pull $(SERVICES)

up:
	@$(COMPOSE) -f "$(COMPOSE_FILE)" up -d $(DAEMON_SERVICES)

down:
	@$(COMPOSE) -f "$(COMPOSE_FILE)" down --remove-orphans

restart:
	@$(COMPOSE) -f "$(COMPOSE_FILE)" restart $(DAEMON_SERVICES)

ps:
	@$(COMPOSE) -f "$(COMPOSE_FILE)" ps

logs:
	@$(COMPOSE) -f "$(COMPOSE_FILE)" logs --tail=100 $(SERVICES)

clean: down