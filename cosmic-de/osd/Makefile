# Patched cosmic-osd: debug test loop, plus a release install.
#
#   make prepare && make build
#   make run          # terminal 1: replaces the session OSD
#   make prompt       # terminal 2: pops the polkit dialog
#   make restore      # put the installed binary back
#   make install      # release build, divert PPA binary, install to /usr/bin

OSD_DIR := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
BUILD_DIR ?= $(OSD_DIR)/build
PATCH_DIR := $(OSD_DIR)/patches
REPO_URL ?= https://github.com/pop-os/cosmic-osd.git
COSMIC_OSD_REV ?= 3d8f746
HELPER := /usr/libexec/polkit-agent-helper-1
TARGET_BIN := /usr/bin/cosmic-osd
DIVERT_BIN := /usr/bin/cosmic-osd.ppa

.PHONY: help prepare build release test test-bin run prompt install restore clean

help:
	@echo "make prepare  - clone $(COSMIC_OSD_REV) into build/ and apply patches/"
	@echo "make build    - debug build of the patched tree"
	@echo "make release  - release build of the patched tree"
	@echo "make test     - run patched cosmic-osd unit tests"
	@echo "make run      - stop session cosmic-osd and run the debug binary"
	@echo "make prompt   - pkexec /bin/true  (needs the test OSD running)"
	@echo "make install  - build release binary and install it to $(TARGET_BIN)"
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
	$(MAKE) test-bin

release: prepare
	$(MAKE) test-bin
	cd "$(BUILD_DIR)" && POLKIT_AGENT_HELPER_1="$(HELPER)" cargo build --release

test: prepare
	$(MAKE) test-bin

test-bin:
	cd "$(BUILD_DIR)" && POLKIT_AGENT_HELPER_1="$(HELPER)" cargo test --bin cosmic-osd

run: build
	-killall -q cosmic-osd
	@echo "patched cosmic-osd running; in another terminal: make prompt"
	cd "$(BUILD_DIR)" && POLKIT_AGENT_HELPER_1="$(HELPER)" RUST_LOG="$${RUST_LOG:-info}" ./target/debug/cosmic-osd

prompt:
	pkexec /bin/true

install: release
	@if ! dpkg-divert --list "$(TARGET_BIN)" | grep -q "$(TARGET_BIN)"; then \
		sudo dpkg-divert --add --rename --divert "$(DIVERT_BIN)" "$(TARGET_BIN)"; \
	fi
	sudo install -m 755 "$(BUILD_DIR)/target/release/cosmic-osd" "$(TARGET_BIN)"
	@mkdir -p "$${XDG_CONFIG_HOME:-$$HOME/.config}/cosmic/com.system76.CosmicOsd/v1"
	@if [ ! -e "$${XDG_CONFIG_HOME:-$$HOME/.config}/cosmic/com.system76.CosmicOsd/v1/show_keyboard_layout_osd" ]; then \
		cp -a "$(OSD_DIR)/config/show_keyboard_layout_osd" \
			"$${XDG_CONFIG_HOME:-$$HOME/.config}/cosmic/com.system76.CosmicOsd/v1/"; \
	fi
	-killall -q cosmic-osd
	@echo "installed release cosmic-osd to $(TARGET_BIN)"

restore:
	-killall -q cosmic-osd
	@sleep 1
	@pgrep -x cosmic-osd >/dev/null || (command -v cosmic-osd >/dev/null && cosmic-osd >/dev/null 2>&1 &)
	@sleep 1
	@pgrep -a -x cosmic-osd || echo "cosmic-osd is not running; start it from the session or: cosmic-osd &"

clean:
	rm -rf "$(BUILD_DIR)"
