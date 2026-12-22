# Manual test loop for patched cosmic-osd. Does not install over /usr/bin.
#
#   make prepare && make build
#   make run          # terminal 1: replaces the session OSD
#   make prompt       # terminal 2: pops the polkit dialog
#   make restore      # put the installed binary back

OSD_DIR := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
BUILD_DIR ?= $(OSD_DIR)/build
PATCH_DIR := $(OSD_DIR)/patches
REPO_URL ?= https://github.com/pop-os/cosmic-osd.git
COSMIC_OSD_REV ?= 3d8f746
HELPER := /usr/libexec/polkit-agent-helper-1

.PHONY: help prepare build run prompt restore clean

help:
	@echo "make prepare  - clone $(COSMIC_OSD_REV) into build/ and apply patches/"
	@echo "make build    - debug build of the patched tree"
	@echo "make run      - stop session cosmic-osd and run the debug binary"
	@echo "make prompt   - pkexec /bin/true  (needs the test OSD running)"
	@echo "make restore  - restart the installed /usr/bin/cosmic-osd"
	@echo "make clean    - remove build/"

prepare:
	@if [ ! -d "$(BUILD_DIR)/.git" ]; then git clone "$(REPO_URL)" "$(BUILD_DIR)"; fi
	cd "$(BUILD_DIR)" && git checkout --detach "$(COSMIC_OSD_REV)" && git reset --hard "$(COSMIC_OSD_REV)" && git clean -fd
	@for patch in "$(PATCH_DIR)"/*.patch; do \
		echo "applying $$patch"; \
		git -C "$(BUILD_DIR)" apply --whitespace=nowarn "$$patch"; \
	done

build: prepare
	cd "$(BUILD_DIR)" && POLKIT_AGENT_HELPER_1="$(HELPER)" cargo build

run: build
	-killall -q cosmic-osd
	@echo "patched cosmic-osd running; in another terminal: make prompt"
	cd "$(BUILD_DIR)" && POLKIT_AGENT_HELPER_1="$(HELPER)" RUST_LOG="$${RUST_LOG:-info}" ./target/debug/cosmic-osd

prompt:
	pkexec /bin/true

restore:
	-killall -q cosmic-osd
	@sleep 1
	@pgrep -x cosmic-osd >/dev/null || (command -v cosmic-osd >/dev/null && cosmic-osd >/dev/null 2>&1 &)
	@sleep 1
	@pgrep -a -x cosmic-osd || echo "cosmic-osd is not running; start it from the session or: cosmic-osd &"

clean:
	rm -rf "$(BUILD_DIR)"
