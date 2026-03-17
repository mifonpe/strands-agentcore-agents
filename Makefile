# ── Strands Bedrock AgentCore — Makefile ──────────────────────────────────────
#
# Usage:
#   make dev                  # Start agent + UI locally with podman compose
#   make build                # Build the ARM64 agent image locally
#   make publish              # Build + push :latest to ECR
#   make publish VERSION=v1.2 # Build + push :latest and :v1.2 to ECR
#   make deploy               # Update AgentCore Runtime + Endpoint to :latest
#   make deploy VERSION=v1.2  # Update AgentCore Runtime + Endpoint to :v1.2
#   make deploy-ui            # Build UI image and run it locally on port 8000
#   make tf-init              # terraform init
#   make tf-apply             # terraform apply
#   make tf-destroy           # terraform destroy (empties S3 buckets first)
#
# Required env vars (or set in .env):
#   AWS_REGION              (default: eu-central-1)
#   AWS_ACCESS_KEY_ID
#   AWS_SECRET_ACCESS_KEY
#   AWS_SESSION_TOKEN
#
# After `terraform apply`, set these from `terraform -chdir=iac output`:
#   ECR_REPO_URL            ecr_repository_url
#   AGENT_RUNTIME_ID        agent_runtime_id
#   AGENT_RUNTIME_ARN       agent_runtime_arn  (role ARN used by the runtime)
#   AGENT_ENDPOINT_NAME     endpoint name (default: <project>_endpoint)
#   DATA_SOURCE_BUCKET      data_source_bucket
#   VECTORS_BUCKET          (if applicable)

-include .env

export AWS_REGION

AWS_REGION          ?= eu-central-1
VERSION             ?= latest
IMAGE_TAG            = $(ECR_REPO_URL):$(VERSION)
IMAGE_TAG_LATEST     = $(ECR_REPO_URL):latest

.PHONY: dev dev-down build ecr-login publish deploy deploy-ui tf-init tf-plan tf-apply tf-destroy

# ── Local development ──────────────────────────────────────────────────────────

dev:
	podman compose up --build

dev-down:
	podman compose down

# ── Image build ────────────────────────────────────────────────────────────────

build:
	podman build --platform linux/arm64 -t strands-agent:local ./agent

# ── ECR publish ────────────────────────────────────────────────────────────────

ecr-login:
	@aws ecr get-login-password --region $(AWS_REGION) | \
	  podman login --username AWS --password-stdin $(ECR_REPO_URL) 

publish: ecr-login
	@if [ "$(VERSION)" = "latest" ]; then \
	  podman build --platform linux/arm64 -t $(IMAGE_TAG_LATEST) ./agent; \
	  podman push $(IMAGE_TAG_LATEST); \
	else \
	  podman build --platform linux/arm64 \
	    -t $(IMAGE_TAG_LATEST) \
	    -t $(IMAGE_TAG) \
	    ./agent; \
	  podman push $(IMAGE_TAG_LATEST); \
	  podman push $(IMAGE_TAG); \
	fi

# ── Deploy new agent version ───────────────────────────────────────────────────
# 1. Updates the AgentCore Runtime to point to the new image (creates a new version).
# 2. Updates the Runtime Endpoint to serve the new version.

deploy:
	@set -e; \
	IMAGE_URI="$(ECR_REPO_URL):$(VERSION)"; \
	echo "Updating runtime to $$IMAGE_URI ..."; \
	RUNTIME_VERSION=$$(aws bedrock-agentcore-control update-agent-runtime \
	  --region $(AWS_REGION) \
	  --agent-runtime-id "$(AGENT_RUNTIME_ID)" \
	  --role-arn "$(AGENT_RUNTIME_ROLE_ARN)" \
	  --network-configuration '{"networkMode":"PUBLIC"}' \
	  --agent-runtime-artifact "{\"containerConfiguration\":{\"containerUri\":\"$$IMAGE_URI\"}}" \
	  --environment-variables "KNOWLEDGE_BASE_ID=$(KNOWLEDGE_BASE_ID),AGENTCORE_MEMORY_ID=$(AGENTCORE_MEMORY_ID),MODEL_ID=$(MODEL_ID),AGENTCORE_GATEWAY_URL=$(AGENTCORE_GATEWAY_URL),GUARDRAIL_ID=$(GUARDRAIL_ID)" \
	  --query 'agentRuntimeVersion' --output text); \
	echo "Created runtime version: $$RUNTIME_VERSION"; sleep 5; \
	aws bedrock-agentcore-control update-agent-runtime-endpoint \
	  --region $(AWS_REGION) \
	  --agent-runtime-id "$(AGENT_RUNTIME_ID)" \
	  --endpoint-name "$(AGENT_ENDPOINT_NAME)" \
	  --agent-runtime-version "$$RUNTIME_VERSION"; \
	echo "Endpoint updated to version $$RUNTIME_VERSION"

# ── Deploy UI ──────────────────────────────────────────────────────────────────

deploy-ui:
	cd ui && podman build . -t ui:latest
	@podman run \
	  -e AWS_ACCESS_KEY_ID=$(AWS_ACCESS_KEY_ID) \
	  -e AWS_SECRET_ACCESS_KEY=$(AWS_SECRET_ACCESS_KEY) \
	  -e AGENT_RUNTIME_ARN=$(AGENT_RUNTIME_ARN) \
	  -p 8000:8000 \
	  ui:latest

# ── Terraform ──────────────────────────────────────────────────────────────────

tf-init:
	terraform -chdir=iac init

tf-plan:
	terraform -chdir=iac plan

tf-apply:
	terraform -chdir=iac apply

tf-destroy:
	@echo "Emptying S3 buckets before destroy..."
	@aws s3 rm s3://$(DATA_SOURCE_BUCKET) --recursive 2>/dev/null || true
	terraform -chdir=iac destroy
