# Patched cosmic-settings: Desktop → On-screen display toggles for CosmicOsd keys.
#
#   make prepare && make build
#   make test
#   make install      # release build and install to ~/.local/bin

SETTINGS_DIR := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
CACHE_DIR := $(if $(XDG_CACHE_HOME),$(XDG_CACHE_HOME),$(HOME)/.cache)
BUILD_DIR ?= $(CACHE_DIR)/cosmic-de/settings
PATCH_DIR := $(SETTINGS_DIR)/patches
REPO_URL ?= https://github.com/pop-os/cosmic-settings.git
COSMIC_SETTINGS_REV ?= 33991c1
LOCAL_BIN := $(HOME)/.local/bin
TARGET_BIN := $(LOCAL_BIN)/cosmic-settings
# TARGET_BIN := /usr/bin/cosmic-settings
# DIVERT_BIN := /usr/bin/cosmic-settings.ppa

.PHONY: help prepare build release test test-bin install restore clean

help:
	@echo "make prepare  - clone $(COSMIC_SETTINGS_REV) into $(BUILD_DIR) and apply patches/"
	@echo "make build    - debug build of the patched tree"
	@echo "make release  - release build of the patched tree"
	@echo "make test     - run patched on-screen-display unit tests"
	@echo "make install  - build release binary and install it to $(TARGET_BIN)"
	@echo "make restore  - stop cosmic-settings so it can be opened again"
	@echo "make clean    - remove $(BUILD_DIR)"

prepare:
	@mkdir -p "$(dir $(BUILD_DIR))"
	@if [ ! -d "$(BUILD_DIR)/.git" ]; then git clone "$(REPO_URL)" "$(BUILD_DIR)"; fi
	cd "$(BUILD_DIR)" && git checkout --detach "$(COSMIC_SETTINGS_REV)" && git reset --hard "$(COSMIC_SETTINGS_REV)" && git clean -fd
	@for patch in "$(PATCH_DIR)"/*.patch; do \
		echo "applying $$patch"; \
		git -C "$(BUILD_DIR)" apply --whitespace=nowarn "$$patch"; \
	done

build: prepare
	cd "$(BUILD_DIR)" && cargo build -p cosmic-settings
	$(MAKE) test-bin

release: prepare
	$(MAKE) test-bin
	cd "$(BUILD_DIR)" && cargo build -p cosmic-settings --release

test: prepare
	$(MAKE) test-bin

test-bin:
	cd "$(BUILD_DIR)" && { \
		out=$$(cargo test -p cosmic-settings --bin cosmic-settings on_screen_display 2>&1); \
		status=$$?; \
		printf '%s\n' "$$out"; \
		if [ $$status -ne 0 ]; then exit $$status; fi; \
		printf '%s\n' "$$out" | grep -Eq 'running [1-9][0-9]* tests?' || { \
			echo "on_screen_display tests did not run" >&2; \
			exit 1; \
		}; \
	}

install: release
	# @if ! dpkg-divert --list /usr/bin/cosmic-settings | grep -q /usr/bin/cosmic-settings; then \
	# 	sudo dpkg-divert --add --rename --divert /usr/bin/cosmic-settings.ppa /usr/bin/cosmic-settings; \
	# fi
	# sudo install -m 755 "$(BUILD_DIR)/target/release/cosmic-settings" /usr/bin/cosmic-settings
	mkdir -p "$(LOCAL_BIN)"
	install -m 755 "$(BUILD_DIR)/target/release/cosmic-settings" "$(TARGET_BIN)"
	killall -q cosmic-settings || true
	@echo "installed release cosmic-settings to $(TARGET_BIN)"

restore:
	killall -q cosmic-settings || true
	@echo "start Settings from the session or: cosmic-settings"

clean:
	rm -rf "$(BUILD_DIR)"
