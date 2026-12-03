.PHONY: start stop clean ps logs

start:
	docker compose up -d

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
