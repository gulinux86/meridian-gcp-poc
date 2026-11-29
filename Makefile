# Meridian PoC: deploy sequence (design D6)
#   make bootstrap init base image deploy smoke
# Project-specific values live in terraform/envs/poc/terraform.tfvars (see terraform.tfvars.example).

SHELL        := /bin/bash
.SHELLFLAGS  := -eu -o pipefail -c

PROJECT_ID   ?= $(shell gcloud config get-value project 2>/dev/null)
REGION       ?= europe-west1
STATE_BUCKET ?= $(PROJECT_ID)-tfstate
TF_ENV       := terraform/envs/poc
TF_BOOT      := terraform/bootstrap
TAG          := $(shell git rev-parse --short=7 HEAD)
TF           := terraform -chdir=$(TF_ENV)
TF_VARS      := -var image_tag=$(TAG)

.PHONY: help bootstrap init base check-clean image image-docker deploy smoke destroy destroy-bootstrap lock fmt validate test

help:
	@grep -E '^[a-z-]+:.*##' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-18s %s\n", $$1, $$2}'

bootstrap: ## Create the state bucket (local state, deployer's own credentials)
	terraform -chdir=$(TF_BOOT) init -input=false
	terraform -chdir=$(TF_BOOT) apply -var project_id=$(PROJECT_ID) -var region=$(REGION)

init: ## Init the root against the GCS backend
	$(TF) init -input=false -backend-config=bucket=$(STATE_BUCKET) -backend-config=prefix=envs/poc

base: ## Enable APIs and create Artifact Registry (needed before the first image)
	$(TF) apply $(TF_VARS) -target=module.project_services -target=module.artifact_registry

check-clean:
	@if [ -n "$$(git status --porcelain)" ]; then \
	  echo "ERROR: working tree is not clean. Commit and push before building, so the image tag ($(TAG)) names the exact code."; \
	  git status --short; exit 1; \
	fi

image: check-clean ## Build and push with Cloud Build (dedicated build SA), tagged with the short commit SHA
	gcloud builds submit app --project=$(PROJECT_ID) --region=$(REGION) \
	  --config=app/cloudbuild.yaml \
	  --substitutions=_IMAGE="$$($(TF) output -raw repository_url)/health:$(TAG)" \
	  --service-account="$$($(TF) output -raw build_service_account)" \
	  --gcs-source-staging-dir="gs://$$($(TF) output -raw build_staging_bucket)/source"

image-docker: check-clean ## Fallback (Cloud Build failing >10 min): local docker build + push, same tag
	REPO="$$($(TF) output -raw repository_url)"; \
	gcloud auth configure-docker "$(REGION)-docker.pkg.dev" --quiet; \
	docker build -t "$$REPO/health:$(TAG)" app; \
	docker push "$$REPO/health:$(TAG)"

deploy: ## Full apply, running image $(TAG)
	$(TF) apply $(TF_VARS)

smoke: ## Assert GET /health: five keys in order, db/secret ok, commit and region match
	URL="$$($(TF) output -raw health_url)"; \
	EXPECTED_REGION="$$($(TF) output -raw region)"; \
	BODY="$$(curl -fsS --max-time 15 "$$URL")"; \
	echo "$$BODY"; \
	echo "$$BODY" | jq -e --arg c "$(TAG)" --arg r "$$EXPECTED_REGION" \
	  '(keys_unsorted == ["candidate","commit","region","db","secret"]) and .db == "ok" and .secret == "ok" and .commit == $$c and .region == $$r' >/dev/null \
	  && echo "SMOKE OK" || { echo "SMOKE FAILED"; exit 1; }

destroy: ## Tear down the root stack (C10)
	$(TF) destroy $(TF_VARS)

destroy-bootstrap: ## Then remove the state bucket (empties versioned objects)
	terraform -chdir=$(TF_BOOT) apply -var project_id=$(PROJECT_ID) -var region=$(REGION) -var force_destroy=true
	terraform -chdir=$(TF_BOOT) destroy -var project_id=$(PROJECT_ID) -var region=$(REGION) -var force_destroy=true

lock: ## Regenerate provider lock files for linux_amd64 + darwin_arm64
	for d in $(TF_ENV) $(TF_BOOT); do \
	  terraform -chdir=$$d init -backend=false -input=false >/dev/null; \
	  terraform -chdir=$$d providers lock -platform=linux_amd64 -platform=darwin_arm64; \
	done

fmt: ## Check Terraform formatting
	terraform fmt -check -recursive terraform

validate: ## Validate root and bootstrap without a backend
	for d in $(TF_ENV) $(TF_BOOT); do \
	  terraform -chdir=$$d init -backend=false -input=false >/dev/null && terraform -chdir=$$d validate; \
	done

test: ## App unit tests
	cd app && npm test
