# Task runner: short, memorable commands for long ones. `make help` lists them.
# (Makefiles are everywhere in DevOps repos - reading them is how you learn a new codebase.)
SHELL := /bin/bash
.DEFAULT_GOAL := help
VENV ?= .venv
PY := $(VENV)/bin/python
export PATH := $(CURDIR)/$(VENV)/bin:$(PATH)

.PHONY: help
help: ## Show this help
	@awk 'BEGIN {FS = ":.*##"} /^[a-zA-Z0-9_-]+:.*##/ { printf "  \033[36m%-14s\033[0m %s\n", $$1, $$2 } /^##@/ { printf "\n\033[1m%s\033[0m\n", substr($$0, 5) }' $(MAKEFILE_LIST)

##@ Develop
$(VENV)/bin/activate: requirements-dev.txt
	python3 -m venv $(VENV)
	$(VENV)/bin/pip install --require-hashes -r requirements-dev.txt
	touch $@

.PHONY: install
install: $(VENV)/bin/activate ## Create .venv and install all dependencies (hash-checked)

.PHONY: run
run: install ## Run the API locally with SQLite (http://localhost:8000/docs)
	uvicorn app.main:app --reload --port 8000

.PHONY: test
test: install ## Unit + API + security tests with coverage
	pytest --cov

.PHONY: lint
lint: install ## Ruff lint + format check + mypy
	ruff check . && ruff format --check . && mypy app

.PHONY: fmt
fmt: install ## Auto-format and auto-fix
	ruff format . && ruff check --fix .

.PHONY: security
security: install ## Bandit + pip-audit + gitleaks
	bandit -c pyproject.toml -r app
	pip-audit --require-hashes --disable-pip -r requirements.txt
	gitleaks git --log-opts=HEAD --redact .

.PHONY: ci
ci: install ## Run every CI gate locally with a scoreboard
	scripts/ci/check-all.sh

.PHONY: lock
lock: install ## Re-lock dependencies after editing requirements*.in
	pip-compile --generate-hashes --strip-extras --allow-unsafe -o requirements.txt requirements.in
	pip-compile --generate-hashes --strip-extras --allow-unsafe -o requirements-dev.txt requirements-dev.in

.PHONY: generate
generate: install ## Regenerate the Grafana dashboard and PrometheusRule
	python3 monitoring/grafana/build_dashboard.py
	python3 scripts/gen-prometheusrule.py

##@ Containers
.PHONY: up
up: ## docker compose: app + PostgreSQL + Prometheus + Grafana
	@test -f .env || (cp .env.example .env && echo "Created .env from .env.example - edit the passwords")
	docker compose up -d --build
	@echo "API http://localhost:8000/docs | Prometheus http://localhost:9090 | Grafana http://localhost:3000"

.PHONY: down
down: ## Stop the compose stack (keeps data volumes)
	docker compose down

.PHONY: logs
logs: ## Follow app logs
	docker compose logs -f app

.PHONY: load
load: ## Generate traffic for the dashboards (URL=http://localhost:8000 RPS=10)
	python3 scripts/loadgen.py --url $(or $(URL),http://localhost:8000) --rps $(or $(RPS),10) --duration 0

.PHONY: k6
k6: ## k6 load test with latency/error thresholds
	k6 run -e BASE_URL=$(or $(URL),http://localhost:8000) load/k6-smoke.js

.PHONY: smoke
smoke: ## Smoke test a running deployment (URL=...)
	scripts/smoke-test.sh $(or $(URL),http://localhost:8000)

##@ Kubernetes (local kind cluster)
.PHONY: kind-up
kind-up: ## Create kind cluster, build + load image, deploy
	scripts/kind-up.sh

.PHONY: kind-down
kind-down: ## Delete the kind cluster
	scripts/kind-down.sh

.PHONY: monitoring
monitoring: ## Install Prometheus + Grafana (kube-prometheus-stack) into the cluster
	scripts/monitoring-up.sh

.PHONY: doctor
doctor: ## Explain unhealthy pods (NS=taskflow)
	python3 scripts/k8s_doctor.py -n $(or $(NS),taskflow)

.PHONY: chaos
chaos: ## Break something at random - then find and fix it
	scripts/chaos/break.sh

.PHONY: fix
fix: ## Restore the desired state after a chaos incident
	scripts/chaos/fix.sh

.PHONY: backup
backup: ## pg_dump the in-cluster database (NS=taskflow)
	NAMESPACE=$(or $(NS),taskflow) scripts/db-backup.sh

##@ GCP
.PHONY: tf-plan
tf-plan: ## terraform plan
	terraform -chdir=terraform plan

.PHONY: tf-apply
tf-apply: ## terraform apply
	terraform -chdir=terraform apply

.PHONY: gcp-pause
gcp-pause: ## Scale GKE nodes to 0 (stop paying for VMs)
	scripts/gcp/cost-saver.sh pause

.PHONY: gcp-resume
gcp-resume: ## Scale GKE nodes back up
	scripts/gcp/cost-saver.sh resume

.PHONY: clean
clean: ## Remove caches and local artifacts
	rm -rf .pytest_cache .mypy_cache .ruff_cache .coverage coverage.xml reports htmlcov taskflow.db
