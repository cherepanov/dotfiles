# Install or remove one skill at a time:
#   make link-pinecil-firmware
#   make unlink-pinecil-firmware
#   make link-es15-firmware
#   make unlink-es15-firmware
#   make link SKILL=pinecil-firmware
#   make unlink SKILL=pinecil-firmware

ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
DEST_DIR := $(HOME)/.agents/skills
SKILL_NAMES := $(sort $(notdir $(patsubst %/SKILL.md,%,$(wildcard $(ROOT)/*/SKILL.md))))

.PHONY: help list link unlink $(addprefix link-,$(SKILL_NAMES)) $(addprefix unlink-,$(SKILL_NAMES))

help:
	@printf '%s\n' \
		'make list' \
		'make link-<skill>' \
		'make unlink-<skill>' \
		'make link SKILL=<skill>' \
		'make unlink SKILL=<skill>'
	@printf 'skills: %s\n' "$(SKILL_NAMES)"

list:
	@for skill in $(SKILL_NAMES); do \
		src="$(ROOT)/$$skill"; \
		dest="$(DEST_DIR)/$$skill"; \
		if [ -L "$$dest" ] && [ "$$(readlink -f "$$dest")" = "$$src" ]; then \
			state=linked; \
		elif [ -e "$$dest" ] || [ -L "$$dest" ]; then \
			state=blocked; \
		else \
			state=absent; \
		fi; \
		printf '%-8s %s -> %s\n' "$$state" "$$dest" "$$src"; \
	done

link:
	@test -n "$(SKILL)" || { echo "SKILL is required, e.g. make link SKILL=pinecil-firmware" >&2; exit 2; }
	@src="$(ROOT)/$(SKILL)"; dest="$(DEST_DIR)/$(SKILL)"; \
		test -f "$$src/SKILL.md" || { echo "unknown skill: $(SKILL)" >&2; exit 2; }; \
		mkdir -p "$(DEST_DIR)"; \
		if [ -L "$$dest" ] && [ "$$(readlink -f "$$dest")" = "$$src" ]; then \
			echo "already linked: $$dest"; \
			exit 0; \
		fi; \
		if [ -e "$$dest" ] || [ -L "$$dest" ]; then \
			echo "refusing to replace existing $$dest" >&2; \
			exit 1; \
		fi; \
		ln -s "$$src" "$$dest"; \
		echo "linked $$dest -> $$src"

unlink:
	@test -n "$(SKILL)" || { echo "SKILL is required, e.g. make unlink SKILL=pinecil-firmware" >&2; exit 2; }
	@src="$(ROOT)/$(SKILL)"; dest="$(DEST_DIR)/$(SKILL)"; \
		test -f "$$src/SKILL.md" || { echo "unknown skill: $(SKILL)" >&2; exit 2; }; \
		if [ ! -e "$$dest" ] && [ ! -L "$$dest" ]; then \
			echo "already absent: $$dest"; \
			exit 0; \
		fi; \
		if [ -L "$$dest" ] && [ "$$(readlink -f "$$dest")" = "$$src" ]; then \
			rm "$$dest"; \
			echo "unlinked $$dest"; \
			exit 0; \
		fi; \
		echo "refusing to remove $$dest; it is not our symlink" >&2; \
		exit 1

$(addprefix link-,$(SKILL_NAMES)):
	@$(MAKE) --no-print-directory link SKILL=$(patsubst link-%,%,$@)

$(addprefix unlink-,$(SKILL_NAMES)):
	@$(MAKE) --no-print-directory unlink SKILL=$(patsubst unlink-%,%,$@)
