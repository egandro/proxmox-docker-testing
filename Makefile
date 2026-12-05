.PHONY: start prepare stop clean mrproper ps logs network cluster shared certs pbs images

up: start network cluster shared certs pbs

images:
	$(MAKE) -f Makefile.images build-pve build-pbs

start: prepare
	docker compose up -d

prepare:
	@docker run --rm --user 0:0 \
		-v "$(CURDIR)/storage:/storage" \
		--entrypoint /bin/bash smallstep/step-ca:latest \
		-c 'mkdir -p /storage/step-ca/certs && chown -R 1000:1000 /storage/step-ca'

network:
	./scripts/vmbr1.sh host

cluster:
	./scripts/create-cluster.sh

shared:
	./scripts/shared.sh

certs:
	./scripts/certs.sh

pbs:
	./scripts/pbs.sh

stop:
	docker compose down

# use: sudo make clean
clean:
	-docker compose down
	# Keep shared templates, ISOs, and PBS data.
	rm -rf ./storage ./shared/images ./shared/import

# use: sudo make mrproper
mrproper:
	-docker compose down
	rm -rf ./storage ./shared

ps:
	docker compose ps

logs:
	docker compose logs -f --tail=100
