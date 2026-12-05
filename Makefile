.PHONY: enforce-password pbs-guard start prepare stop clean mrproper ps logs network cluster shared certs pbs images ca-packages renew

up: start network cluster shared certs pbs

start: ca-packages
	docker compose up -d

stop:
	docker compose down

# Ensure .env exists and its password values are not empty or placeholders.
# Missing or placeholder values are replaced with generated 128-bit passwords.
# Existing non-placeholder values are left untouched.
enforce-password:
	@./scripts/enforce-password.sh

prepare: enforce-password pbs-guard
	@docker run --rm --user 0:0 \
		-v "$(CURDIR)/step-ca:/step-ca" \
		--entrypoint /bin/bash smallstep/step-ca:latest \
		-c 'mkdir -p /step-ca/certs && chown -R 1000:1000 /step-ca'

# A start killed during PBS's first-time datastore init leaves a bare .chunks
# without datastore.cfg, and PBS then crash-loops with EEXIST. Remove it only if
# the chunk store is pristine (<=1 file); otherwise stop and let the user decide.
pbs-guard:
	@[ -d shared/pbs/data/datastore/.chunks ] || exit 0; \
	docker run --rm --user 0:0 -v "$(CURDIR)/shared/pbs:/p" --entrypoint /bin/sh smallstep/step-ca:latest -c ' \
		[ -s /p/config/datastore.cfg ] && exit 0; \
		n=$$(find /p/data/datastore/.chunks -type f | head -2 | wc -l); \
		if [ "$$n" -le 1 ]; then echo "Removing half-initialised PBS datastore"; rm -rf /p/data/datastore/.chunks /p/data/datastore/.lock; \
		else echo "PBS has chunks but no datastore.cfg; not deleting. Inspect shared/pbs/data/datastore" >&2; exit 1; fi'

network:
	./scripts/vmbr1.sh host

cluster:
	./scripts/create-cluster.sh

shared:
	./scripts/shared.sh

certs:
	./scripts/certs.sh

pbs: enforce-password
	./scripts/pbs.sh

images:
	$(MAKE) -f Makefile.images build-pve build-pbs

ca-packages: prepare
	docker compose up -d step-ca
	./scripts/build-ca-packages.sh

renew: certs

# use: sudo make clean
clean:
	-docker compose down
	# Keep step-ca, shared templates, ISOs, and PBS data.
	rm -rf ./storage ./shared/images ./shared/import

# use: sudo make mrproper
mrproper:
	-docker compose down
	rm -rf ./storage ./shared ./step-ca

ps:
	docker compose ps

logs:
	docker compose logs -f --tail=100