SHELL := /bin/bash

.PHONY: all list list-compose list-debian build build-debian \
	workspace package install install-debian clean clean-debian

all: build

list:
	@printf 'Native Debian packages:\n'
	@$(MAKE) -s -C debian list
	@printf '\nCompose services:\n'
	@$(MAKE) -s -C compose list

list-compose:
	@$(MAKE) -C compose list

list-debian:
	@$(MAKE) -C debian list

build: build-debian

build-debian:
	@$(MAKE) -C debian build

workspace:
	@$(MAKE) -C colcon build

package: build-debian

install: install-debian

install-debian:
	@$(MAKE) -C debian install

clean: clean-debian

clean-debian:
	@$(MAKE) -C debian clean
