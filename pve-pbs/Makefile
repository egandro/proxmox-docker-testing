.PHONY: start stop clean

start:
	docker compose up -d

stop:
	docker compose down

# use: sudo make clean
clean:
	-docker compose down
	rm -rf ./storage
