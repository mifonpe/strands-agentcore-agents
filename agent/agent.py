"""
Strands Agent served via FastAPI.

This agent:
- Uses Claude Sonnet 4.6 via Amazon Bedrock for inference
- Optionally retrieves context from a Bedrock Knowledge Base (RAG)
- Optionally persists conversation memory via AgentCore Memory
- Is served as an HTTP service by FastAPI + uvicorn on port 8080

Streaming:
- Send `Accept: text/event-stream` to receive a Server-Sent Events stream.
- Each chunk is emitted as `data: <text>\n\n`; the stream ends with `data: [DONE]\n\n`.
- Omit the header (or send `Accept: application/json`) for the original JSON response.
"""

import json
import logging
import os
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict

import boto3
from fastapi import FastAPI, HTTPException, Request
from fastapi.responses import StreamingResponse
from pydantic import BaseModel
from strands import Agent
from strands.models import BedrockModel

# ── Configuration from environment variables ──────────────────────────────────
AWS_REGION = os.environ.get("AWS_REGION", "eu-central-1")
AWS_ACCESS_KEY_ID = os.environ.get("AWS_ACCESS_KEY_ID")
AWS_SECRET_ACCESS_KEY = os.environ.get("AWS_SECRET_ACCESS_KEY")
KNOWLEDGE_BASE_ID = os.environ.get("KNOWLEDGE_BASE_ID")
MEMORY_ID = os.environ.get("AGENTCORE_MEMORY_ID")
MODEL_ID = os.environ.get("MODEL_ID", "anthropic.claude-sonnet-4-6-v1:0")
LOG_LEVEL = os.environ.get("LOG_LEVEL", "INFO").upper()
AGENTCORE_GATEWAY_URL = os.environ.get("AGENTCORE_GATEWAY_URL")
GUARDRAIL_ID = os.environ.get("GUARDRAIL_ID")

logging.basicConfig(
    level=getattr(logging, LOG_LEVEL, logging.INFO),
    format="%(levelname)s | %(name)s | %(message)s",
    handlers=[logging.StreamHandler()],
)
logger = logging.getLogger(__name__)

# ── Load system prompt from file ───────────────────────────────────────────────
SYSTEM_PROMPT = Path(__file__).parent / "prompts" / "system_prompt.txt"
system_prompt = SYSTEM_PROMPT.read_text()

# ── Boto3 session: use explicit keys if provided, otherwise rely on the role ──
if AWS_ACCESS_KEY_ID and AWS_SECRET_ACCESS_KEY:
    boto3_session = boto3.Session(
        aws_access_key_id=AWS_ACCESS_KEY_ID,
        aws_secret_access_key=AWS_SECRET_ACCESS_KEY,
        region_name=AWS_REGION,
    )
    logger.info("🔑 Using explicit AWS access keys for authentication")
else:
    boto3_session = boto3.Session(region_name=AWS_REGION)
    logger.info("🎭 Using IAM role for authentication")

# ── Bedrock model (Claude Sonnet 4.6) ─────────────────────────────────────────
_model_kwargs: dict = dict(model_id=MODEL_ID, boto_session=boto3_session)
if GUARDRAIL_ID:
    _model_kwargs.update(guardrail_id=GUARDRAIL_ID, guardrail_version="DRAFT", guardrail_trace="enabled")
    logger.info("🛡️ Guardrail enabled (guardrail_id=%s)", GUARDRAIL_ID)
else:
    logger.info("🛡️ Guardrail disabled — GUARDRAIL_ID not set")

model = BedrockModel(**_model_kwargs)

# ── Optional: AgentCore Memory imports (loaded once if MEMORY_ID is set) ──────
# The session_manager is created per-request to support per-request session/actor IDs.
AgentCoreMemoryConfig = None
AgentCoreMemorySessionManager = None
RetrievalConfig = None

if MEMORY_ID:
    from bedrock_agentcore.memory.integrations.strands.config import (
        AgentCoreMemoryConfig,
        RetrievalConfig,
    )
    from bedrock_agentcore.memory.integrations.strands.session_manager import (
        AgentCoreMemorySessionManager,
    )

    # Warm up: create a temporary session manager to validate connectivity and log status
    _warmup_config = AgentCoreMemoryConfig(
        memory_id=MEMORY_ID,
        session_id="default-session",
        actor_id="default-user",
        retrieval_config={
            "/summaries/{actorId}/{sessionId}/": RetrievalConfig(top_k=5, relevance_score=0.5),
            "/preferences/{actorId}/": RetrievalConfig(top_k=10, relevance_score=0.3),
            "/facts/{actorId}/": RetrievalConfig(top_k=10, relevance_score=0.3),
        },
    )
    _warmup_manager = AgentCoreMemorySessionManager(_warmup_config, region_name=AWS_REGION)
    logger.info("🧠 Memory enabled (memory_id=%s)", MEMORY_ID)
else:
    logger.info("💤 Memory disabled — AGENTCORE_MEMORY_ID not set")

# ── Optional: Knowledge Base (RAG) tool ───────────────────────────────────────
# Only enabled when KNOWLEDGE_BASE_ID is set.
tools = []

if KNOWLEDGE_BASE_ID:
    from strands_tools import retrieve

    os.environ.setdefault("BEDROCK_KNOWLEDGE_BASE_ID", KNOWLEDGE_BASE_ID)
    tools.append(retrieve)
    logger.info("📚 Knowledge Base enabled (knowledge_base_id=%s)", KNOWLEDGE_BASE_ID)
else:
    logger.info("📭 Knowledge Base disabled — KNOWLEDGE_BASE_ID not set")

# ── Optional: AgentCore Gateway MCP tools ─────────────────────────────────────
# When AGENTCORE_GATEWAY_URL is set, a fresh MCPClient is opened per-request
# (inside _build_per_request_agent) so the MCP session lifecycle matches the
# HTTP request lifecycle. The client factory is stored here at module level.
_gateway_mcp_client_factory = None

if AGENTCORE_GATEWAY_URL:
    from mcp_proxy_for_aws.client import aws_iam_streamablehttp_client
    from strands.tools.mcp import MCPClient

    _gateway_url = AGENTCORE_GATEWAY_URL  # capture for lambda closure

    def _gateway_mcp_client_factory():  # type: ignore[misc]
        return MCPClient(
            lambda: aws_iam_streamablehttp_client(
                endpoint=_gateway_url,
                aws_region=AWS_REGION,
                aws_service="bedrock-agentcore",
            )
        )

    logger.info("🔌 AgentCore Gateway enabled (url=%s)", AGENTCORE_GATEWAY_URL)
else:
    logger.info("🔌 AgentCore Gateway disabled — AGENTCORE_GATEWAY_URL not set")

# ── FastAPI app ────────────────────────────────────────────────────────────────
app = FastAPI(title="Strands Agent Server", version="1.0.0")


class InvocationRequest(BaseModel):
    # AgentCore playground sends the payload directly (e.g. {"prompt": "..."})
    # but our UI wraps it as {"input": {"prompt": "..."}}. Accept both.
    prompt: str = ""
    session_id: str = "default-session"
    actor_id: str = "default-user"
    messages: list = []
    input: Dict[str, Any] = {}


class InvocationResponse(BaseModel):
    output: Dict[str, Any]


def _build_session_manager(session_id: str, actor_id: str):
    """Create a per-request AgentCore Memory session manager (or None if memory is disabled)."""
    if MEMORY_ID and AgentCoreMemoryConfig and AgentCoreMemorySessionManager:
        per_request_config = AgentCoreMemoryConfig(
            memory_id=MEMORY_ID,
            session_id=session_id,
            actor_id=actor_id,
            retrieval_config={
                "/summaries/{actorId}/{sessionId}/": RetrievalConfig(top_k=5, relevance_score=0.5),
                "/preferences/{actorId}/": RetrievalConfig(top_k=10, relevance_score=0.3),
                "/facts/{actorId}/": RetrievalConfig(top_k=10, relevance_score=0.3),
            },
        )
        return AgentCoreMemorySessionManager(per_request_config, region_name=AWS_REGION)
    return None


def _build_agent(request_tools: list, session_manager, history: list) -> Agent:
    """Create a fresh Agent instance for a single request."""
    return Agent(
        model=model,
        tools=request_tools,
        system_prompt=system_prompt,
        session_manager=session_manager,
        messages=history if history else None,
        callback_handler=None,  # Required for stream_async — disables default print callback
    )


def _parse_request(request: InvocationRequest) -> tuple[str, str, str, list]:
    """Return (user_message, session_id, actor_id, prior_messages)."""
    if request.prompt:
        return request.prompt, request.session_id, request.actor_id, request.messages
    return (
        request.input.get("prompt", ""),
        request.input.get("session_id", "default-session"),
        request.input.get("actor_id", "default-user"),
        request.input.get("messages", []),
    )


async def _stream_with_gateway(user_message: str, session_manager, history: list):
    """Async generator that opens a fresh MCP session, streams the agent response,
    then closes the session — keeping the MCPClient alive for the full stream duration."""
    gateway_client = _gateway_mcp_client_factory()
    gateway_client.__enter__()
    try:
        gateway_tools = gateway_client.list_tools_sync()
        request_tools = tools + list(gateway_tools)
        per_request_agent = _build_agent(request_tools, session_manager, history)
        try:
            async for event in per_request_agent.stream_async(user_message):
                if "data" in event:
                    yield f"data: {json.dumps(event['data'])}\n\n"
            yield "data: [DONE]\n\n"
        except Exception as e:
            logger.exception("Streaming agent error: %s", e)
            yield f"data: [ERROR] {str(e)}\n\n"
    finally:
        gateway_client.__exit__(None, None, None)


@app.post("/invocations")
async def invoke_agent(request: Request):
    try:
        body = await request.json()
        invocation_request = InvocationRequest(**body)

        user_message, session_id, actor_id, prior_messages = _parse_request(invocation_request)

        if not user_message:
            raise HTTPException(
                status_code=400,
                detail="No prompt found in input. Please provide a 'prompt' key in the input.",
            )

        # Seed the agent with prior conversation turns so it has full context.
        # The UI sends all messages including the current user prompt as the last entry;
        # we pass everything except that last entry as history, then invoke with the prompt.
        history = prior_messages[:-1] if len(prior_messages) > 1 else []

        accept = request.headers.get("accept", "application/json")
        session_manager = _build_session_manager(session_id, actor_id)

        if "text/event-stream" in accept:
            # ── STREAMING PATH ─────────────────────────────────────────────────
            if _gateway_mcp_client_factory is not None:
                # The async generator manages the MCPClient lifecycle for the full stream duration.
                return StreamingResponse(
                    _stream_with_gateway(user_message, session_manager, history),
                    media_type="text/event-stream",
                    headers={
                        "Cache-Control": "no-cache",
                        "Connection": "keep-alive",
                        "X-Accel-Buffering": "no",
                    },
                )
            else:
                per_request_agent = _build_agent(tools, session_manager, history)

                async def generate():
                    try:
                        async for event in per_request_agent.stream_async(user_message):
                            if "data" in event:
                                chunk = event["data"]
                                yield f"data: {json.dumps(chunk)}\n\n"
                        yield "data: [DONE]\n\n"
                    except Exception as e:
                        logger.exception("Streaming agent error: %s", e)
                        yield f"data: [ERROR] {str(e)}\n\n"

                return StreamingResponse(
                    generate(),
                    media_type="text/event-stream",
                    headers={
                        "Cache-Control": "no-cache",
                        "Connection": "keep-alive",
                        "X-Accel-Buffering": "no",
                    },
                )

        else:
            # ── NON-STREAMING PATH ─────────────────────────────────────────────
            if _gateway_mcp_client_factory is not None:
                gateway_client = _gateway_mcp_client_factory()
                with gateway_client:
                    gateway_tools = gateway_client.list_tools_sync()
                    request_tools = tools + list(gateway_tools)
                    per_request_agent = _build_agent(request_tools, session_manager, history)
                    result = per_request_agent(user_message)
            else:
                per_request_agent = _build_agent(tools, session_manager, history)
                result = per_request_agent(user_message)

            response = {
                "message": result.message,
                "timestamp": datetime.now(timezone.utc).isoformat(),
                "model": MODEL_ID,
            }
            return InvocationResponse(output=response)

    except HTTPException:
        raise
    except Exception as e:
        logger.exception("Agent processing failed: %s", e)
        raise HTTPException(status_code=500, detail=f"Agent processing failed: {str(e)}")


@app.get("/ping")
async def ping():
    return {"status": "healthy"}


if __name__ == "__main__":
    import uvicorn

    uvicorn.run(app, host="0.0.0.0", port=8080)
