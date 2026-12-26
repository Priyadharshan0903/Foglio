.PHONY: build run test mcp bundle app dev dev-app dev-backend dev-db dev-db-stop dev-test dev-invite github-app dev-stop server-check server-lint server-test server-format dmg install prepare-update install-built update-app clean

DEV_COMPOSE = docker compose -f compose.yaml -f compose.dev.yaml

build:
	./scripts/swiftpm.sh debug build

# Runs the raw binary — fine for quick checks, but it has no Info.plist so
# macOS treats it as a background process. Use `make app` for the real thing.
run: build
	./scripts/swiftpm.sh debug run Foglio

# `swift test` is unusable without Xcode (see Package.swift), so the suite is a
# plain executable.
test: TEST_CONFIG = debug
dev-test: TEST_CONFIG = dev
test dev-test:
	@./scripts/swiftpm.sh $(TEST_CONFIG) build --product FoglioMCP
	@./scripts/swiftpm.sh $(TEST_CONFIG) run FoglioTests

mcp:
	@./scripts/swiftpm.sh debug build --product FoglioMCP

bundle:
	@./scripts/bundle.sh debug

app: bundle
	@open build/Foglio.app

# The app can also run on its own with make dev-app.
dev: dev-backend
	@$(MAKE) dev-app

dev-app:
	@./scripts/bundle.sh dev
	@open "build/Foglio Dev.app"

dev-backend:
	@docker info >/dev/null 2>&1 || { echo "Start Docker Desktop, or use make dev-app for just the Mac app."; exit 1; }
	@mkdir -p .build/dev-api
	@cp /etc/ssl/cert.pem .build/dev-api/ca.pem
	@CGO_ENABLED=0 GOOS=linux GOCACHE="$(CURDIR)/.build/dev-go-cache" go build -C server -mod=readonly -trimpath -o ../.build/dev-api/foglio ./cmd/foglio
	@BUILDX_CONFIG="$${BUILDX_CONFIG:-$(CURDIR)/.build/dev-buildx}" $(DEV_COMPOSE) up --build --detach
	@curl --noproxy '*' --fail --silent --show-error --retry 15 --retry-connrefused --retry-delay 1 --max-time 4 http://127.0.0.1:8788/healthz
	@echo "  Foglio API ready at http://127.0.0.1:8788"

# Registers a GitHub App for this Mac and saves its keys in .env. For a hosted server,
# add PUBLIC_URL=https://its-address. That app is public and its keys go in .env.hosted.
github-app:
	@go run -C server ./cmd/github-app "$(CURDIR)/.env$(if $(PUBLIC_URL),.hosted)" $(if $(PUBLIC_URL),"$(PUBLIC_URL)")

# Creates a disposable owner and demo team on the running development server.
dev-invite:
	@./scripts/dev-invite.sh

dev-db:
	@$(DEV_COMPOSE) ps --services --status running | grep -qx api || $(MAKE) dev-backend
	@$(DEV_COMPOSE) up --detach --no-recreate adminer
	@curl --noproxy '*' --fail --silent --show-error --retry 10 --retry-connrefused --retry-delay 1 --max-time 4 http://127.0.0.1:8790/ >/dev/null
	@echo "Adminer at http://127.0.0.1:8790/?pgsql=postgres&username=foglio&db=foglio"

dev-db-stop:
	@$(DEV_COMPOSE) stop adminer

# Lints and tests the server. CI also checks that the generated queries are up to date.
# Needs Docker for a throwaway database.
server-check:
	@./scripts/backend.sh check

server-lint:
	@./scripts/backend.sh lint

# For one test: make server-test ARGS="-run TestNotes ./internal/modules/notes"
server-test:
	@./scripts/backend.sh test $(ARGS)

server-format:
	@./scripts/backend.sh format

dev-stop:
	@$(DEV_COMPOSE) --profile db-ui down

# A release build wrapped in a drag-to-install disk image.
dmg:
	@./scripts/dmg.sh release

# Replaces the copy in ~/Applications from that image. No admin rights needed:
# /Applications is writable only by the admin group, ~/Applications by you.
install: dmg
	@./scripts/install.sh

# Prepare all artifacts before an agent requests filesystem permission to install.
prepare-update: dmg
	@npm --prefix website run build

# Use the bundle just packaged by prepare-update; no DMG mounting is needed.
install-built:
	@./scripts/install.sh build/Foglio.app
	@cmp build/Foglio.app/Contents/MacOS/Foglio "$(HOME)/Applications/Foglio.app/Contents/MacOS/Foglio"
	@cmp build/Foglio.app/Contents/MacOS/FoglioMCP "$(HOME)/Applications/Foglio.app/Contents/MacOS/FoglioMCP"
	@echo "Installed app and MCP helper match the prepared build."

# Portable entrypoint for people and agents; sequential even with make -j.
update-app: prepare-update
	@$(MAKE) install-built

clean:
	rm -rf .build build
