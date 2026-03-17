# ARM64 container for Amazon Bedrock AgentCore Runtime
# Uses uv for fast dependency management
# --platform=linux/arm64: matches AgentCore's required architecture.
# On Apple Silicon (M1/M2/M3) this runs natively; on Intel Mac Docker uses QEMU emulation.
FROM --platform=linux/arm64 ghcr.io/astral-sh/uv:python3.11-bookworm-slim

WORKDIR /app

# Install curl for healthcheck (ignore stale repo metadata caused by clock skew)
RUN apt-get update \
    && apt-get install -y --no-install-recommends curl \
    && rm -rf /var/lib/apt/lists/*

# Copy dependency files first (layer caching)
COPY pyproject.toml uv.lock ./

# Install only the agent dependencies (no dev/UI extras)
# --no-install-project: skip installing the local package itself (scripts-only project)
RUN uv sync --frozen --no-cache --no-dev --no-install-project

# Copy agent source code and prompts
COPY ./agent.py ./
COPY ./prompts/ ./prompts/

# AgentCore Runtime listens on port 8080
EXPOSE 8080

# When AGENT_OBSERVABILITY_ENABLED=true the AWS OTEL distro wraps uvicorn so
# traces and logs are exported to CloudWatch. Disabled by default for local dev.
CMD ["uv", "run", "--no-project", "sh", "-c", \
  "if [ \"$AGENT_OBSERVABILITY_ENABLED\" = \"true\" ]; then \
     exec opentelemetry-instrument uvicorn agent:app --host 0.0.0.0 --port 8080; \
   else \
     exec uvicorn agent:app --host 0.0.0.0 --port 8080; \
   fi"]
