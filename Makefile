.PHONY: enforce-password pbs-guard start deploy-ca prepare stop clean mrproper ps logs check network cluster certs pbs cephfs pdm ntfy images ca-packages ca-packages-if-needed renew proxmox-monitoring-token

up: deploy-ca network cluster certs pbs pdm ntfy

start: enforce-password
	docker compose up -d
	-@if docker container inspect capmox-bugfix-registry >/dev/null 2>&1; then docker start capmox-bugfix-registry >/dev/null 2>&1 || true; fi

deploy-ca: ca-packages-if-needed
	docker compose up -d
	./scripts/docker-deploy-ca.sh ca

# Explicit rebuild: always regenerates all three CA packages.
ca-packages: prepare
	docker compose up -d step-ca
	./scripts/build-ca-packages.sh --force

# Used by deploy-ca/up: rebuilds only missing or outdated packages.
ca-packages-if-needed: prepare
	docker compose up -d step-ca
	./scripts/build-ca-packages.sh

# Stop containers without removing them so in-container state (CA trust,
# certificates) survives; use `make clean`/`make mrproper` to tear down.
stop:
	docker compose stop
	-@if docker container inspect capmox-bugfix-registry >/dev/null 2>&1; then docker stop capmox-bugfix-registry >/dev/null 2>&1 || true; fi

check:
	./scripts/check.sh

# Ensure .env exists and empty password values are filled.
# Empty values are replaced with generated 128-bit passwords.
# Existing non-empty values are left untouched.
enforce-password:
	@./scripts/enforce-password.sh

prepare: enforce-password pbs-guard
	@docker run --rm --user 0:0 \
		-v "$(CURDIR)/step-ca:/step-ca" \
		--entrypoint /bin/bash smallstep/step-ca:latest \
		-c 'mkdir -p /step-ca/certs /step-ca/public && chown -R 1000:1000 /step-ca'

# A start killed during PBS's first-time datastore init leaves a bare .chunks
# without datastore.cfg, and PBS then crash-loops with EEXIST. Remove it only if
# the chunk store is pristine (<=1 file); otherwise stop and let the user decide.
pbs-guard:
	@[ -d storage/pbs/data/datastore/.chunks ] || exit 0; \
	docker run --rm --user 0:0 -v "$(CURDIR)/storage/pbs:/p" --entrypoint /bin/sh smallstep/step-ca:latest -c ' \
		[ -s /p/config/datastore.cfg ] && exit 0; \
		n=$$(find /p/data/datastore/.chunks -type f | head -2 | wc -l); \
		if [ "$$n" -le 1 ]; then echo "Removing half-initialised PBS datastore"; rm -rf /p/data/datastore/.chunks /p/data/datastore/.lock; \
		else echo "PBS has chunks but no datastore.cfg; not deleting. Inspect storage/pbs/data/datastore" >&2; exit 1; fi'

network:
	./scripts/vmbr1.sh host
	-@if docker container inspect capmox-bugfix-registry >/dev/null 2>&1; then docker network connect --ip 172.16.173.250 pve-cluster_vmbr1 capmox-bugfix-registry >/dev/null 2>&1 || true; fi

cluster:
	./scripts/create-cluster.sh
	@if docker exec pve1 pvesm status --storage local-zfs >/dev/null 2>&1; then \
		docker exec pve1 pvesm set local-zfs --content images,rootdir,backup,iso,vztmpl,snippets; \
	else \
		docker exec pve1 pvesm add dir local-zfs --path /storage/local-zfs --content images,rootdir,backup,iso,vztmpl,snippets; \
	fi

certs:
	./scripts/certs.sh

pbs: enforce-password
	./scripts/pbs.sh

# Create a lab CephFS backed by sparse files in /storage/fakeloops (requires a PVE cluster).
cephfs:
	./scripts/cephfs.sh

# Register Proxmox Datacenter Manager with PVE and PBS.
pdm: deploy-ca
	./scripts/pdm.sh

# Configure ntfy webhook notification targets in PVE and PBS.
ntfy:
	./scripts/ntfy.sh

images:
	$(MAKE) -f Makefile.images build-pve build-pbs build-pdm

renew: certs

# Create/refresh the read-only PVE token used by proxmox-monitoring.
proxmox-monitoring-token:
	./scripts/create-token.sh pve1 monitoring

# use: sudo make clean
clean:
	-docker compose down
	-@for c in $$(docker network inspect pve-cluster_vmbr1 --format '{{range .Containers}}{{.Name}} {{end}}' 2>/dev/null); do docker network disconnect -f pve-cluster_vmbr1 "$$c" >/dev/null 2>&1 || true; done
	-@docker network rm pve-cluster_vmbr1 >/dev/null 2>&1 || true
	-@if command -v dmsetup >/dev/null 2>&1; then for dm in $$(dmsetup ls 2>/dev/null | awk '/^ceph--/ {print $$1}'); do dmsetup remove "$$dm" || true; done; fi
	-@for dev in $$(losetup -a 2>/dev/null | awk -F': ' '/osd-pve[0-9]+\.img/ {print $$1}'); do losetup -d "$$dev" || true; done
	@if command -v chattr >/dev/null 2>&1; then chattr -R -i ./storage 2>/dev/null || true; fi
	# Keep step-ca, ./storage/pbs and downloaded Talos images.
	rm -rf ./storage/pve1 ./storage/pve2 ./storage/pve3 ./storage/pdm ./storage/jumphost ./storage/ntfy ./storage/fakeloops ./storage/local-zfs-pve*

# use: sudo make mrproper
mrproper:
	-docker compose down
	-@for c in $$(docker network inspect pve-cluster_vmbr1 --format '{{range .Containers}}{{.Name}} {{end}}' 2>/dev/null); do docker network disconnect -f pve-cluster_vmbr1 "$$c" >/dev/null 2>&1 || true; done
	-@docker network rm pve-cluster_vmbr1 >/dev/null 2>&1 || true
	@if command -v chattr >/dev/null 2>&1; then chattr -R -i ./storage 2>/dev/null || true; fi
	rm -rf ./storage ./step-ca

ps:
	docker compose ps

logs:
	docker compose logs -f --tail=100