# Makefile for SHIRE GSW (YAMCS)
.PHONY: all clean command-list command-send command-interactive container copy-gsw-files help logs runtime start stop shell test timeline-list timeline-save timeline-load
.DEFAULT_GOAL := help

# Variables
# YAMCS_IMAGE is the GSW-specific build image. Kept separate from BUILD_IMAGE
# (which the top-level Makefile exports for FSW/sim) so it isn't shadowed.
YAMCS_IMAGE := ghcr.io/voyagertechnologies-public/shire-yamcs:0.0.0
export MISSION ?= drm
export RUNTIME_GSW ?= shire-gsw-$(MISSION)
export SPACECRAFT ?= sat-1
export IMAGE_TAG ?= $(SPACECRAFT)
VISUAL_ASSET_CONTEXT := ../build/visualization-assets/$(MISSION)/$(SPACECRAFT)

# Main targets
help:
	@echo "SHIRE GSW (YAMCS) Makefile"
	@echo ""
	@echo "Usage: make [target]"
	@echo ""
	@echo "Targets:"
	@awk 'BEGIN {FS = ":.*##"; printf ""} /^[a-zA-Z_-]+:.*?##/ { printf "  %-20s %s\n", $$1, $$2 }' $(MAKEFILE_LIST)

all: runtime ## Build and prepare GSW for runtime

clean: stop ## Clean up GSW build artifacts and containers
	@rm -rf src/main/yamcs/mdb/components 2>/dev/null || true
	@rm -rf src/main/yamcs/displays/components 2>/dev/null || true
	@rm -rf src/main/yamcs/procedures/components 2>/dev/null || true
	@rm -rf src/main/yamcs/uplink 2>/dev/null || true
	@rm -f src/main/yamcs/mdb/ccsds.xtce src/main/yamcs/mdb/sim_42_truth.xtce \
		src/main/yamcs/mdb/shire_server.xtce src/main/yamcs/mdb/shire_ground.xtce src/main/yamcs/mdb/shire_visual.xtce src/main/yamcs/displays/SpaceVehicle.par \
		src/main/yamcs/procedures/CheckoutTest.ycs 2>/dev/null || true

command-list: ## List all available YAMCS commands
	python3 yamcs_commander.py --list

command-send: ## Send a command (usage: make command-send CMD=/path/to/cmd ARGS="key=val,key2=val2")
	python3 yamcs_commander.py --command $(CMD) $(if $(ARGS),--args "$(ARGS)")

command-interactive: ## Start interactive command mode
	python3 yamcs_commander.py --interactive

container: Dockerfile.yamcs ## Build the YAMCS development image from this checkout
	@command -v docker >/dev/null 2>&1 || { echo "Error: docker is not installed or not in PATH."; exit 1; }
	@docker build -t $(YAMCS_IMAGE) -f Dockerfile.yamcs .

copy-gsw-files: ## Copy component and mission-level GSW files from the outer repo
	@mkdir -p src/main/yamcs/mdb/components
	@rm -rf src/main/yamcs/mdb/components/*
	@for comp_dir in ../comp/*/gsw; do \
		if [ -d "$$comp_dir" ]; then \
			comp_name=$$(basename $$(dirname "$$comp_dir")); \
			mkdir -p "src/main/yamcs/mdb/components/$$comp_name"; \
			cp -f "$$comp_dir"/* "src/main/yamcs/mdb/components/$$comp_name/" 2>/dev/null || true; \
		fi; \
	done
	@mkdir -p src/main/yamcs/displays/components
	@rm -rf src/main/yamcs/displays/components/*
	@for disp_dir in ../comp/*/gsw/displays; do \
		if [ -d "$$disp_dir" ]; then \
			comp_name=$$(basename $$(dirname $$(dirname "$$disp_dir"))); \
			mkdir -p "src/main/yamcs/displays/components/$$comp_name"; \
			cp -f "$$disp_dir"/* "src/main/yamcs/displays/components/$$comp_name/" 2>/dev/null || true; \
		fi; \
	done
	@mkdir -p src/main/yamcs/procedures/components
	@rm -rf src/main/yamcs/procedures/components/*
	@for proc_dir in ../comp/*/gsw/procedures; do \
		if [ -d "$$proc_dir" ]; then \
			comp_name=$$(basename $$(dirname $$(dirname "$$proc_dir"))); \
			mkdir -p "src/main/yamcs/procedures/components/$$comp_name"; \
			cp -f "$$proc_dir"/* "src/main/yamcs/procedures/components/$$comp_name/" 2>/dev/null || true; \
		fi; \
	done
	@# Mission-level GSW files (not tied to one component): authored in
	@# ../cfg/$(MISSION)/gsw/, staged here the same way as the
	@# per-component files above. Not committed in this submodule (see
	@# .gitignore) -- always freshly copied from the outer repo.
	@# Only the component directories are cleared above, so clear the loose mission-level files
	@# too. Without this a mission is built with whatever the previously built mission staged.
	@# Subdirectories are untouched: mdb/cfs is tracked and the components directories are cleared above.
	@find src/main/yamcs/mdb -maxdepth 1 -type f -name '*.xtce' -delete
	@find src/main/yamcs/displays -maxdepth 1 -type f -delete
	@find src/main/yamcs/procedures -maxdepth 1 -type f -delete
	@if [ -d ../cfg/$(MISSION)/gsw ]; then \
		cp -f ../cfg/$(MISSION)/gsw/*.xtce src/main/yamcs/mdb/ 2>/dev/null || true; \
		cp -f ../cfg/$(MISSION)/gsw/displays/* src/main/yamcs/displays/ 2>/dev/null || true; \
		cp -f ../cfg/$(MISSION)/gsw/procedures/* src/main/yamcs/procedures/ 2>/dev/null || true; \
	fi
	@# Resolved EPS wiring overrides the checked-in default MDB and stacks.
	@if [ -f ../build/$(MISSION)/scenario/eps.xtce ]; then cp -f ../build/$(MISSION)/scenario/eps.xtce src/main/yamcs/mdb/components/eps/eps.xtce; fi
	@# Files built with the flight software for the ground to uplink (up_*, such as RTS tables) go into the
	@# image so the entrypoint can put them in the CFDP upload bucket.
	@mkdir -p src/main/yamcs/uplink
	@rm -f src/main/yamcs/uplink/*
	@cp -f ../build/$(MISSION)/$(SPACECRAFT)/fsw/exe/cpu1/cf/up_* src/main/yamcs/uplink/ 2>/dev/null || true
	@# Resolved telemetry limits (yellow and red XTCE alarm ranges) replace the definitions they apply to.
	@if [ -d ../build/$(MISSION)/scenario/mdb ]; then cp -rf ../build/$(MISSION)/scenario/mdb/. src/main/yamcs/mdb/; fi
	@if [ -d ../build/$(MISSION)/scenario/eps-stacks ]; then \
		cp -f ../build/$(MISSION)/scenario/eps-stacks/*.ycs src/main/yamcs/procedures/components/eps/; \
	fi

logs: ## Show GSW container logs
	docker logs -f $(RUNTIME_GSW)

runtime: copy-gsw-files
	python3 ../tools/shire-visual-assets.py --mission $(MISSION) --spacecraft $(SPACECRAFT) --output $(VISUAL_ASSET_CONTEXT)
	docker build --pull=false --network=none --build-context visual-assets=$(VISUAL_ASSET_CONTEXT) -t $(RUNTIME_GSW):$(IMAGE_TAG) -f Dockerfile.gsw --build-arg USER_ID=$(shell id -u) --build-arg GROUP_ID=$(shell id -g) .

start: ## Start GSW container
	docker run --rm -it \
		--name $(RUNTIME_GSW) \
		--network host \
		-p 8090:8090 \
		-v gsw-data:/app/yamcs-data \
		$(RUNTIME_GSW):$(SPACECRAFT)

shell: ## Get shell access to running GSW container
	docker exec -it $(RUNTIME_GSW) /bin/bash

stop: ## Stop and remove GSW container
	docker stop $(RUNTIME_GSW) 2>/dev/null || true
	docker rm $(RUNTIME_GSW) 2>/dev/null || true

test: container ## Run tests
	docker run --rm -v $(CURDIR):$(CURDIR) -w $(CURDIR) --user $(shell id -u):$(shell id -g) $(YAMCS_IMAGE) ./mvnw test
	docker run --rm --network none --entrypoint sh -v $(CURDIR):$(CURDIR) -w $(CURDIR) --user $(shell id -u):$(shell id -g) $(YAMCS_IMAGE) test-uplink-selection.sh
	docker run --rm --network none --entrypoint sh -v $(CURDIR):$(CURDIR) -w $(CURDIR) --user $(shell id -u):$(shell id -g) $(YAMCS_IMAGE) test-upload-validation.sh

timeline-list: ## List all timeline views
	python3 yamcs_timeline.py list

timeline-save: ## Save timelines (usage: make timeline-save FILE=backup.json)
	python3 yamcs_timeline.py save $(FILE)

timeline-load: ## Load timelines (usage: make timeline-load FILE=backup.json)
	python3 yamcs_timeline.py load $(FILE)
