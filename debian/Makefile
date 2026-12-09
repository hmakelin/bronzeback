SHELL := /bin/bash

ROOT_DIR := $(abspath ..)
DIST_DIR ?= $(ROOT_DIR)/dist/debian

PACKAGE_CONTROL_FILES := $(filter-out $(CURDIR)/mavstream/% $(CURDIR)/geostream/%,\
	$(sort $(wildcard $(CURDIR)/*/debian/control)))
SOURCE_PACKAGE_DIRS := $(shell for control in $(PACKAGE_CONTROL_FILES); do \
	if grep -q '^Source:' "$$control"; then dirname "$$control" | sed 's#/debian$$##'; fi; \
done | sort)
DIRECT_PACKAGE_DIRS := $(shell for control in $(PACKAGE_CONTROL_FILES); do \
	if ! grep -q '^Source:' "$$control"; then dirname "$$control" | sed 's#/debian$$##'; fi; \
done | sort)
ALL_PACKAGE_NAMES := $(shell { \
	for control in $(PACKAGE_CONTROL_FILES); do \
		sed -n 's/^Source:[[:space:]]*//p' "$$control" | head -n1; \
		if ! grep -q '^Source:' "$$control"; then \
			sed -n 's/^Package:[[:space:]]*//p' "$$control" | head -n1; \
		fi; \
	done; \
} | sed '/^$$/d' | sort -u)

.PHONY: all list build package install clean

all: build

list:
	@printf '%s\n' $(ALL_PACKAGE_NAMES)

build: package

package:
	@mkdir -p "$(DIST_DIR)"
	@set -e; \
	for package_dir in $(SOURCE_PACKAGE_DIRS); do \
		package_name="$$(sed -n 's/^Source:[[:space:]]*//p' "$$package_dir/debian/control" | head -n1)"; \
		echo "==> Building source package: $$package_name"; \
		cd "$$package_dir" && dpkg-buildpackage -us -uc -b; \
		artifact_dir="$$(dirname "$$package_dir")"; \
		find "$$artifact_dir" -maxdepth 1 -type f \( \
			-name "$$package_name"'_*.deb' -o \
			-name "$$package_name"'_*.buildinfo' -o \
			-name "$$package_name"'_*.changes' \
		\) -exec mv -f {} "$(DIST_DIR)/" \;; \
		for binary_name in $$(sed -n 's/^Package:[[:space:]]*//p' "$$package_dir/debian/control"); do \
			find "$$artifact_dir" -maxdepth 1 -type f -name "$$binary_name"'_*.deb' \
				-exec mv -f {} "$(DIST_DIR)/" \;; \
		done; \
	done; \
	for package_dir in $(DIRECT_PACKAGE_DIRS); do \
		package_name="$$(sed -n 's/^Package:[[:space:]]*//p' "$$package_dir/debian/control" | head -n1)"; \
		echo "==> Building direct package: $$package_name"; \
		dpkg-deb --build "$$package_dir" "$(DIST_DIR)/$$package_name.deb"; \
	done

install: package
	sudo apt install ./$(patsubst $(ROOT_DIR)/%,%,$(DIST_DIR))/*.deb

clean:
	rm -rf "$(DIST_DIR)"
	@set -e; \
	for package_dir in $(SOURCE_PACKAGE_DIRS); do \
		package_name="$$(sed -n 's/^Source:[[:space:]]*//p' "$$package_dir/debian/control" | head -n1)"; \
		artifact_dir="$$(dirname "$$package_dir")"; \
		find "$$artifact_dir" -maxdepth 1 -type f \( \
			-name "$$package_name"'_*.deb' -o \
			-name "$$package_name"'_*.buildinfo' -o \
			-name "$$package_name"'_*.changes' \
		\) -delete; \
		rm -rf "$$package_dir/debian/.debhelper"; \
		rm -f "$$package_dir/debian/files"; \
		rm -f "$$package_dir/debian/"*.debhelper.log; \
	done