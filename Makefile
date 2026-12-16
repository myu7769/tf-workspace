# Teardown is a first-class target here, not an afterthought. On a free-tier
# account the difference between a finished demo and a surprise bill is whether
# `make destroy` is one command or a half-remembered sequence.
#
# Usage:
#   make validate            static checks on every root configuration
#   make plan ENV=dev        plan the dev environment
#   make destroy ENV=dev     tear the dev environment down
#   make cost ENV=dev        what is currently running and billable

ENV ?= dev
DIR := envs/$(ENV)
ROOTS := bootstrap envs/dev envs/prod
AWS_REGION ?= ap-northeast-2

TF ?= terraform
TF_PLAN_FLAGS := -input=false -lock-timeout=5m

.DEFAULT_GOAL := help
.PHONY: help fmt fmt-check validate init plan apply destroy park unpark graph scan bootstrap-init bootstrap-apply check-env

help: ## Show this help
	@grep -hE '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | \
		awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2}'
	@echo
	@echo "  ENV defaults to dev. Override with ENV=prod."

check-env: ## Fail early if ENV names a directory that does not exist
	@test -d "$(DIR)" || { echo "No such environment: $(DIR)"; exit 1; }

fmt: ## Rewrite every file to canonical format
	$(TF) fmt -recursive

fmt-check: ## Fail if anything is not canonically formatted (what CI runs)
	$(TF) fmt -check -recursive -diff

validate: ## init -backend=false and validate every root configuration
	@set -e; for d in $(ROOTS); do \
		echo "==> $$d"; \
		$(TF) -chdir=$$d init -backend=false -input=false > /dev/null; \
		$(TF) -chdir=$$d validate -no-color; \
	done

init: check-env ## Initialise the environment against the S3 backend
	@test -f "$(DIR)/backend.hcl" || { \
		echo "$(DIR)/backend.hcl is missing."; \
		echo "Copy $(DIR)/backend.hcl.example and fill it in from the"; \
		echo "bootstrap outputs. See the README, 'Bootstrap, then apply'."; \
		exit 1; }
	$(TF) -chdir=$(DIR) init -input=false -backend-config=backend.hcl

plan: check-env ## Plan the environment
	$(TF) -chdir=$(DIR) plan $(TF_PLAN_FLAGS)

apply: check-env ## Apply the environment
	$(TF) -chdir=$(DIR) apply $(TF_PLAN_FLAGS)

park: check-env ## Scale the application tier to zero without destroying anything
	@asg=$$($(TF) -chdir=$(DIR) output -raw autoscaling_group_name); \
	aws autoscaling update-auto-scaling-group --region $(AWS_REGION) \
		--auto-scaling-group-name "$$asg" --min-size 0 --desired-capacity 0; \
	echo "Parked $$asg. The NAT Gateway, the ALB and RDS are still billable:"; \
	echo "use 'make destroy' to stop paying for those."

unpark: check-env ## Restore the application tier to the configured capacity
	$(TF) -chdir=$(DIR) apply $(TF_PLAN_FLAGS)

graph: ## Regenerate the Terraform dependency graph (needs graphviz)
	@mkdir -p docs
	$(TF) -chdir=envs/dev graph | dot -Tsvg > docs/terraform-graph.svg
	@echo "Wrote docs/terraform-graph.svg. graph.svg is the hand-drawn"
	@echo "architecture diagram and is not generated from the code."

scan: ## Run Checkov exactly as CI does
	checkov --directory . --framework terraform --quiet --compact \
		--output cli --output sarif --output-file-path console,results.sarif

bootstrap-init: ## Initialise the bootstrap configuration, which uses local state
	$(TF) -chdir=bootstrap init -input=false

bootstrap-apply: ## Create the state bucket, the lock table and the OIDC roles
	$(TF) -chdir=bootstrap apply -input=false

destroy: check-env ## Tear the environment down. Set CONFIRM=yes for prod.
	@if [ "$(ENV)" = "prod" ] && [ "$(CONFIRM)" != "yes" ]; then \
		echo "Refusing to destroy prod without CONFIRM=yes."; \
		echo "The ALB and the database also carry deletion_protection, which"; \
		echo "has to be turned off and applied before a destroy can succeed."; \
		exit 1; \
	fi
	$(TF) -chdir=$(DIR) destroy $(TF_PLAN_FLAGS)
	@echo
	@echo "Destroyed $(ENV). Two things Terraform does not remove:"
	@echo "  - the Secrets Manager secret holding the RDS master password,"
	@echo "    which AWS keeps for a recovery window and bills nothing for"
	@echo "  - CloudWatch log groups written by the workload, if any"
	@echo "Confirm the bill is back to zero in the Billing console the next day."
