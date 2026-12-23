# Patched cosmic-osd: debug test loop, plus a release install.
#
#   make prepare && make build
#   make run          # terminal 1: replaces the session OSD
#   make prompt       # terminal 2: pops the polkit dialog
#   make restore      # put the installed binary back
#   make install      # release build and install to ~/.local/bin

OSD_DIR := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
CACHE_DIR := $(if $(XDG_CACHE_HOME),$(XDG_CACHE_HOME),$(HOME)/.cache)
BUILD_DIR ?= $(CACHE_DIR)/cosmic-de/osd
PATCH_DIR := $(OSD_DIR)/patches
REPO_URL ?= https://github.com/pop-os/cosmic-osd.git
COSMIC_OSD_REV ?= 3d8f746
HELPER := /usr/libexec/polkit-agent-helper-1
LOCAL_BIN := $(HOME)/.local/bin
TARGET_BIN := $(LOCAL_BIN)/cosmic-osd
# TARGET_BIN := /usr/bin/cosmic-osd
# DIVERT_BIN := /usr/bin/cosmic-osd.ppa

.PHONY: help prepare build release test test-bin run prompt install restore wait-osd clean

help:
	@echo "make prepare  - clone $(COSMIC_OSD_REV) into $(BUILD_DIR) and apply patches/"
	@echo "make build    - debug build of the patched tree"
	@echo "make release  - release build of the patched tree"
	@echo "make test     - run patched cosmic-osd unit tests"
	@echo "make run      - stop session cosmic-osd and run the debug binary"
	@echo "make prompt   - pkexec /bin/true  (needs the test OSD running)"
	@echo "make install  - build release binary and install it to $(TARGET_BIN)"
	@echo "make restore  - stop cosmic-osd so cosmic-session can restart it from PATH"
	@echo "make clean    - remove $(BUILD_DIR)"

prepare:
	@mkdir -p "$(dir $(BUILD_DIR))"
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
	killall -q cosmic-osd || true
	@echo "patched cosmic-osd running; in another terminal: make prompt"
	cd "$(BUILD_DIR)" && POLKIT_AGENT_HELPER_1="$(HELPER)" RUST_LOG="$${RUST_LOG:-info}" ./target/debug/cosmic-osd

prompt:
	pkexec /bin/true

install: release
	# @if ! dpkg-divert --list /usr/bin/cosmic-osd | grep -q /usr/bin/cosmic-osd; then \
	# 	sudo dpkg-divert --add --rename --divert /usr/bin/cosmic-osd.ppa /usr/bin/cosmic-osd; \
	# fi
	# sudo install -m 755 "$(BUILD_DIR)/target/release/cosmic-osd" /usr/bin/cosmic-osd
	mkdir -p "$(LOCAL_BIN)"
	install -m 755 "$(BUILD_DIR)/target/release/cosmic-osd" "$(TARGET_BIN)"
	@mkdir -p "$${XDG_CONFIG_HOME:-$$HOME/.config}/cosmic/com.system76.CosmicOsd/v1"
	@if [ ! -e "$${XDG_CONFIG_HOME:-$$HOME/.config}/cosmic/com.system76.CosmicOsd/v1/show_keyboard_layout_osd" ]; then \
		cp -a "$(OSD_DIR)/config/show_keyboard_layout_osd" \
			"$${XDG_CONFIG_HOME:-$$HOME/.config}/cosmic/com.system76.CosmicOsd/v1/"; \
	fi
	@$(MAKE) restore
	@echo "installed release cosmic-osd to $(TARGET_BIN)"

restore:
	killall -q cosmic-osd || true
	@$(MAKE) wait-osd

# cosmic-session restarts the installed binary. Starting cosmic-osd here races
# that restart and leaves an unsupervised copy outside the session.
wait-osd:
	@sleep 1
	@if pgrep -x cosmic-osd >/dev/null; then \
		pgrep -a -x cosmic-osd; \
	else \
		echo "cosmic-osd is not running; log out and back in so cosmic-session starts it"; \
	fi

clean:
	rm -rf "$(BUILD_DIR)"
