# Chainlit UI — local development container
FROM ghcr.io/astral-sh/uv:python3.11-bookworm-slim

WORKDIR /app

# Copy dependency files first (layer caching)
COPY pyproject.toml uv.lock ./

# Install UI dependencies (skip building the project itself — app.py is not a package)
RUN uv sync --frozen --no-cache --no-install-project

# Copy UI source
COPY app.py ./

# Chainlit listens on port 8000
EXPOSE 8000

CMD ["/app/.venv/bin/chainlit", "run", "app.py", "--host", "0.0.0.0", "--port", "8000"]
