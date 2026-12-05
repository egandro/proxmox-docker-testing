.PHONY: start prepare stop clean mrproper ps logs network cluster shared certs pbs images ca-packages renew

up: start network cluster shared certs pbs

images:
	$(MAKE) -f Makefile.images build-pve build-pbs

start: ca-packages
	docker compose up -d

prepare:
	@docker run --rm --user 0:0 \
		-v "$(CURDIR)/step-ca:/step-ca" \
		--entrypoint /bin/bash smallstep/step-ca:latest \
		-c 'mkdir -p /step-ca/certs && chown -R 1000:1000 /step-ca'

network:
	./scripts/vmbr1.sh host

cluster:
	./scripts/create-cluster.sh

shared:
	./scripts/shared.sh

certs:
	./scripts/certs.sh

ca-packages: prepare
	docker compose up -d step-ca
	./scripts/build-ca-packages.sh

renew: certs

pbs:
	./scripts/pbs.sh

stop:
	docker compose down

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
