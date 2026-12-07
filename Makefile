.PHONY: build test install clean

build:
	go build -o bin/sbxctl ./cmd/sbxctl

test:
	go vet ./...
	go test ./...

# Copies sbxctl to ~/.local/bin and installs this folder's environment as a service.
install: build
	./bin/sbxctl install --no-start

clean:
	rm -rf bin
