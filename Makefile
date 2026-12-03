# Build all Proxmox Docker images from this checkout.
#
# Defaults match the current feature branches:
#   PVE       -> refactor/ssh-simplify
#   PBS/PDM/PMG -> feat/ssh
#
# Examples:
#   make build
#   make build BRANCH=master
#   make build PVE_BRANCH=master BRANCH=master
#   make -j4 build
#   make build-pbs
#   make images

ROOT ?= ..

BRANCH ?= feat/ssh
PVE_BRANCH ?= refactor/ssh-simplify
PBS_BRANCH ?= $(BRANCH)
PDM_BRANCH ?= $(BRANCH)
PMG_BRANCH ?= $(BRANCH)

.PHONY: build build-pve build-pbs build-pdm build-pmg images

build: build-pve build-pbs build-pdm build-pmg

build-pve:
	@echo "==> pve ($(PVE_BRANCH))"
	@git -C $(ROOT)/proxmox-docker fetch origin && \
	 { git -C $(ROOT)/proxmox-docker switch $(PVE_BRANCH) 2>/dev/null || \
	   git -C $(ROOT)/proxmox-docker switch -c $(PVE_BRANCH) --track origin/$(PVE_BRANCH); }
	$(MAKE) -C $(ROOT)/proxmox-docker build

build-pbs:
	@echo "==> pbs ($(PBS_BRANCH))"
	@git -C $(ROOT)/proxmox-backup-docker fetch origin && \
	 { git -C $(ROOT)/proxmox-backup-docker switch $(PBS_BRANCH) 2>/dev/null || \
	   git -C $(ROOT)/proxmox-backup-docker switch -c $(PBS_BRANCH) --track origin/$(PBS_BRANCH); }
	$(MAKE) -C $(ROOT)/proxmox-backup-docker build

build-pdm:
	@echo "==> pdm ($(PDM_BRANCH))"
	@git -C $(ROOT)/proxmox-dm-docker fetch origin && \
	 { git -C $(ROOT)/proxmox-dm-docker switch $(PDM_BRANCH) 2>/dev/null || \
	   git -C $(ROOT)/proxmox-dm-docker switch -c $(PDM_BRANCH) --track origin/$(PDM_BRANCH); }
	$(MAKE) -C $(ROOT)/proxmox-dm-docker build

build-pmg:
	@echo "==> pmg ($(PMG_BRANCH))"
	@git -C $(ROOT)/proxmox-mail-docker fetch origin && \
	 { git -C $(ROOT)/proxmox-mail-docker switch $(PMG_BRANCH) 2>/dev/null || \
	   git -C $(ROOT)/proxmox-mail-docker switch -c $(PMG_BRANCH) --track origin/$(PMG_BRANCH); }
	$(MAKE) -C $(ROOT)/proxmox-mail-docker build

images:
	@docker images --format '{{.Repository}}:{{.Tag}} {{.Size}}' | grep -E '^dockurr/proxmox'
