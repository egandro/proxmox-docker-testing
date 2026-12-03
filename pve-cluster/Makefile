.PHONY: start stop clean ps logs network shared

up: start network shared

start:
	docker compose up -d

network:
	./scripts/vmbr1.sh host

shared:
	./scripts/shared.sh

stop:
	docker compose down

# use: sudo make clean
clean:
	-docker compose down
	# ./shared is intentionally left intact
	rm -rf ./storage

ps:
	docker compose ps

logs:
	docker compose logs -f --tail=100
