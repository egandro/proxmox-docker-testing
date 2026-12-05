# Build all Proxmox Docker images from this checkout.
#
# NOTE: These are our fork repositories and PR branches. Use them until the
# corresponding pull requests are merged upstream; update the repo URLs and
# branch defaults here when that happens.
#
# Defaults match the current feature branches:
#   PVE       -> refactor/ssh-simplify
#   PBS/PDM/PMG -> feat/ssh
#
# Missing repositories are cloned via HTTPS.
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

PVE_REPO ?= https://github.com/egandro/proxmox-docker.git
PBS_REPO ?= https://github.com/egandro/proxmox-backup-docker.git
PDM_REPO ?= https://github.com/egandro/proxmox-dm-docker.git
PMG_REPO ?= https://github.com/egandro/proxmox-mail-docker.git

.PHONY: build build-pve build-pbs build-pdm build-pmg images

build: build-pve build-pbs build-pdm build-pmg

$(ROOT)/proxmox-docker/.git:
	git clone $(PVE_REPO) $(ROOT)/proxmox-docker

$(ROOT)/proxmox-backup-docker/.git:
	git clone $(PBS_REPO) $(ROOT)/proxmox-backup-docker

$(ROOT)/proxmox-dm-docker/.git:
	git clone $(PDM_REPO) $(ROOT)/proxmox-dm-docker

$(ROOT)/proxmox-mail-docker/.git:
	git clone $(PMG_REPO) $(ROOT)/proxmox-mail-docker

build-pve: | $(ROOT)/proxmox-docker/.git
	@echo "==> pve ($(PVE_BRANCH))"
	@git -C $(ROOT)/proxmox-docker fetch origin && \
	 { git -C $(ROOT)/proxmox-docker switch $(PVE_BRANCH) 2>/dev/null || \
	   git -C $(ROOT)/proxmox-docker switch -c $(PVE_BRANCH) --track origin/$(PVE_BRANCH); }
	$(MAKE) -C $(ROOT)/proxmox-docker build

build-pbs: | $(ROOT)/proxmox-backup-docker/.git
	@echo "==> pbs ($(PBS_BRANCH))"
	@git -C $(ROOT)/proxmox-backup-docker fetch origin && \
	 { git -C $(ROOT)/proxmox-backup-docker switch $(PBS_BRANCH) 2>/dev/null || \
	   git -C $(ROOT)/proxmox-backup-docker switch -c $(PBS_BRANCH) --track origin/$(PBS_BRANCH); }
	$(MAKE) -C $(ROOT)/proxmox-backup-docker build

build-pdm: | $(ROOT)/proxmox-dm-docker/.git
	@echo "==> pdm ($(PDM_BRANCH))"
	@git -C $(ROOT)/proxmox-dm-docker fetch origin && \
	 { git -C $(ROOT)/proxmox-dm-docker switch $(PDM_BRANCH) 2>/dev/null || \
	   git -C $(ROOT)/proxmox-dm-docker switch -c $(PDM_BRANCH) --track origin/$(PDM_BRANCH); }
	$(MAKE) -C $(ROOT)/proxmox-dm-docker build

build-pmg: | $(ROOT)/proxmox-mail-docker/.git
	@echo "==> pmg ($(PMG_BRANCH))"
	@git -C $(ROOT)/proxmox-mail-docker fetch origin && \
	 { git -C $(ROOT)/proxmox-mail-docker switch $(PMG_BRANCH) 2>/dev/null || \
	   git -C $(ROOT)/proxmox-mail-docker switch -c $(PMG_BRANCH) --track origin/$(PMG_BRANCH); }
	$(MAKE) -C $(ROOT)/proxmox-mail-docker build

images:
	@docker images --format '{{.Repository}}:{{.Tag}} {{.Size}}' | grep -E '^dockurr/proxmox'
