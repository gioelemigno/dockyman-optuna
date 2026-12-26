VENV_DIR       ?= .venv
PIP            := $(VENV_DIR)/bin/pip
DOCKYMAN       := $(VENV_DIR)/bin/dockyman
UV             := $(VENV_DIR)/bin/uv
DASHBOARD_URL  := http://127.0.0.1:8080/dashboard/
# The worker image uses the same uv version
UV_VERSION     := $(shell sed -n 's/^UV_VERSION=//p' .env 2>/dev/null)
DOCKYMAN_REPO  ?= $(shell sed -n 's/^[[:space:]]*dockyman_repo:[[:space:]]*//p' dockyman.yaml | head -n1 | tr -d '"')
DOCKYMAN_REF   ?= $(shell sed -n 's/^[[:space:]]*dockyman_ref:[[:space:]]*//p' dockyman.yaml | head -n1 | tr -d '"')

# Ensure the venv binaries (ansible-playbook, etc.) are on PATH for all recipes.
export PATH := $(CURDIR)/$(VENV_DIR)/bin:$(PATH)

.DEFAULT_GOAL := help
.PHONY: help lock build dashboard run run-detached down info setup dev clean ensure-dockyman status

# ── Show available commands ──────────────────────────────────────────────────
help:
	@echo "Usage: make <target>"
	@echo ""
	@echo "Targets:"
	@echo "  build   	 	Build Docker images"
	@echo "  lock        	Update uv.lock from pyproject.toml (build does this too)"
	@echo "  run         	Run setup script and start services (ENTER stops them)"
	@echo "  run-detached  	Same, but in the background (stop with: make down)"
	@echo "  dashboard   	Open optuna-dashboard in the browser (run does this too)"
	@echo "  down        	Stop and remove services"
	@echo "  setup       	Run hardware setup script only"
	@echo "  info        	Show hardware and node info"
	@echo "  dev         	Open a shell with dockyman activated"
	@echo "  clean       	Remove virtual environment"
	@echo "  status      	Show status of the dockyman nodes"
	@echo ""
	@echo "Dockyman is auto-installed on first use from dockyman.yaml settings."


ensure-prerequisites:
	@echo "Checking prerequisites..."
	@if ! dpkg -s python3-venv >/dev/null 2>&1; then \
		echo "Installing prerequisites..."; \
		sudo apt update && sudo apt install -y python3-venv; \
	else \
		echo "Prerequisites already installed."; \
	fi

# ── Ensure dockyman is installed in the venv ─────────────────────────────────
ensure-dockyman: ensure-prerequisites
	@if [ ! -x "$(DOCKYMAN)" ]; then \
		echo "dockyman not found in $(VENV_DIR), installing..."; \
		if [ -z "$(DOCKYMAN_REPO)" ]; then \
			echo "Error: dockyman_repo not found in dockyman.yaml.j2."; \
			exit 1; \
		fi; \
		python3 -m venv $(VENV_DIR); \
		$(PIP) install --upgrade pip; \
		if [ -n "$(DOCKYMAN_REF)" ]; then \
			$(PIP) install "git+$(DOCKYMAN_REPO)@$(DOCKYMAN_REF)"; \
		else \
			$(PIP) install "git+$(DOCKYMAN_REPO)"; \
		fi; \
		echo "dockyman installed in $(VENV_DIR)."; \
		echo "Repo: $(DOCKYMAN_REPO)"; \
		echo "Ref:  $(DOCKYMAN_REF)"; \
	fi

# Update uv.lock here, once, so that every worker builds with the same versions
lock: ensure-dockyman
	@[ -n "$(UV_VERSION)" ] || { echo "Error: set UV_VERSION in .env (see .env.example)"; exit 1; }
	@$(UV) --version 2>/dev/null | grep -qF "uv $(UV_VERSION) " || $(PIP) install uv==$(UV_VERSION)
	$(UV) lock --project nodes/worker/src

# ── Build images ─────────────────────────────────────────────────────────────
build: lock
	$(DOCKYMAN) pull
	$(DOCKYMAN) build

# ── Run (hw setup from yaml + docker compose) ────────────────────────────────
run: ensure-dockyman
	-$(DOCKYMAN) setup
	@$(MAKE) --no-print-directory dashboard < /dev/null &
	$(DOCKYMAN) run

run-detached: ensure-dockyman
	-$(DOCKYMAN) setup
	$(DOCKYMAN) run -d
	@$(MAKE) --no-print-directory dashboard

# Wait up to a minute for the dashboard, then open it (or print its address if there is no desktop)
dashboard: ensure-dockyman
	@for i in $$(seq 60); do \
		if $(VENV_DIR)/bin/python -c "import urllib.request; urllib.request.urlopen('$(DASHBOARD_URL)', timeout=2)" 2>/dev/null; then \
			if [ -n "$$DISPLAY$$WAYLAND_DISPLAY" ] && command -v xdg-open >/dev/null; then \
				xdg-open $(DASHBOARD_URL) >/dev/null 2>&1; \
			else \
				echo "Dashboard: $(DASHBOARD_URL)"; \
			fi; \
			exit 0; \
		fi; \
		sleep 1; \
	done; \
	echo "The dashboard is not running at $(DASHBOARD_URL)"; exit 1

# ── Stop services ────────────────────────────────────────────────────────────
down: ensure-dockyman
	$(DOCKYMAN) down

# ── Hardware setup only (display + audio from yaml) ──────────────────────────
setup: ensure-dockyman
	$(DOCKYMAN) setup

# ── Hardware info ────────────────────────────────────────────────────────────
info: ensure-dockyman
	$(DOCKYMAN) info

# ── Open a bash shell with dockyman activated ────────────────────────────────
dev: ensure-dockyman
	@echo "Entering bash with dockyman activated. Type 'exit' to leave."
	@exec bash --init-file $(VENV_DIR)/bin/activate

# ── Remove virtual environment ───────────────────────────────────────────────
clean:
	rm -rf $(VENV_DIR)

# ── Show status of the dockyman nodes ───────────────────────────────────────
status: ensure-dockyman
	$(DOCKYMAN) status