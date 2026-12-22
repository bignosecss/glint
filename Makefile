# Glint — one gateway, one panel, no surprises.
.DEFAULT_GOAL := help
SHELL := /bin/bash
PY := uv --directory gateway
PORT ?= 8787

.PHONY: help dev test test-swift lint fmt check docs-check deploy-docs version up up-models down logs deploy rollback smoke pin app app-run install uitest selftest model clean

help: ## Show this help
	@grep -hE '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-12s\033[0m %s\n", $$1, $$2}'

dev: ## Run the gateway locally on 127.0.0.1:8787 with the stub LLM (uv only, no GPU, no weights, no Docker)
	GLINT_LLM_PROVIDER=stub GLINT_TTS_MODE=none $(PY) run uvicorn app.main:create_app \
	--factory --host 127.0.0.1 --port $(PORT) --reload

test: ## Run the gateway pytest suite (uv, seconds)
	$(PY) run pytest -q

test-swift: ## Run the Mac app's property tests (macOS + Swift, no Xcode)
	@if [ "$$(uname -s)" != "Darwin" ]; then \
		echo "test-swift: skipped (needs macOS)"; \
	elif ! command -v swiftc >/dev/null 2>&1; then \
		echo "test-swift: needs swiftc on macOS" >&2; exit 1; \
	else ./scripts/test-swift.sh; fi

lint: ## Lint and format-check the gateway with ruff
	$(PY) run ruff check .
	$(PY) run ruff format --check .

fmt: ## Apply formatting
	$(PY) run ruff check --fix .
	$(PY) run ruff format .

check: lint test docs-check ## Everything CI would run

docs-check: ## Assert checkable doc claims against the tree (read-only)
	./scripts/docs-check.sh

deploy-docs: ## Stage landing + architecture page and publish them to https://glint.bignose.xyz/ (seoul-derp over SSH)
	./scripts/deploy-docs.sh

version: ## Print the git-derived build identity deploy and the app bundle embed
	./scripts/version.sh

up: ## Start the gateway only (Docker + .env; homelab or any Docker host)
	docker compose up -d gateway
	./scripts/wait-ready.sh 60

up-models: ## Start gateway + model server (Docker, .env, model downloaded via make model)
	docker compose --profile models up -d
	./scripts/wait-ready.sh 180

down: ## Stop the stack
	docker compose --profile models --profile tts --profile obs down

logs: ## Tail all logs
	docker compose logs -f --tail=50

deploy: ## Build, deploy, smoke-test, rotate rollback state (homelab: Docker + .env)
	./scripts/deploy.sh

rollback: ## Return to the previously deployed image (needs a prior make deploy)
	./scripts/rollback.sh

smoke: ## Check a running gateway against the contract (make dev is enough locally)
	./scripts/smoke.sh

pin: ## Resolve image tags to digests in state/pinned.env
	./scripts/pin-images.sh

model: ## Download the GGUF into ./models (homelab or any HF-accessible machine)
	./scripts/fetch-model.sh

app: ## Build Glint.app (release, ad-hoc signed)
	./scripts/bundle-app.sh

install: app ## Copy Glint.app into ~/Applications
	mkdir -p "$(HOME)/Applications"
	rm -rf "$(HOME)/Applications/Glint.app"
	cp -R "build/Glint.app" "$(HOME)/Applications/Glint.app"
	@echo "installed $(HOME)/Applications/Glint.app"

app-run: app ## Build and launch the panel in demo mode
	open -a "$(CURDIR)/build/Glint.app" --args --panel-demo

uitest: ## Drive the real UI through Accessibility (macOS + permission); fails on stalls or broken actions
	./scripts/uitest.sh

selftest: app ## Headless end-to-end check against the configured gateway (needs one running, e.g. make dev)
	./build/Glint.app/Contents/MacOS/Glint --selftest

clean: ## Remove build output and caches (rollback state kept unless CLEAN_STATE=1)
	rm -rf build
	rm -rf gateway/.venv gateway/.pytest_cache gateway/.ruff_cache
	rm -rf mac/.build
	# state/current.env and state/previous.env are the rollback point
	# make rollback needs, so they survive by default; CLEAN_STATE=1 opts in.
	if [ "$$CLEAN_STATE" = "1" ]; then rm -f state/current.env state/previous.env; fi
