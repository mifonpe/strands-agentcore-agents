"""
Chainlit chat UI for the Strands RAG agent.

Supports two invocation modes:
  1. Remote (production): invokes the agent via Amazon Bedrock AgentCore Runtime ARN.
     Set AGENT_RUNTIME_ARN to use this mode.

  2. Local (development): calls the agent container directly via HTTP.
     Set AGENT_ENDPOINT_URL (e.g. http://localhost:8080) to use this mode.
     Used when running both services together with docker-compose.

Usage (remote):
    export AGENT_RUNTIME_ARN=arn:aws:bedrock-agentcore:eu-central-1:ACCOUNT:runtime/ID
    chainlit run app.py

Usage (local):
    export AGENT_ENDPOINT_URL=http://localhost:8080
    chainlit run app.py
"""

import asyncio
import json
import os
import uuid

import aiohttp
import boto3
import chainlit as cl

AWS_REGION = os.environ.get("AWS_REGION", "eu-central-1")
AGENT_RUNTIME_ARN = os.environ.get("AGENT_RUNTIME_ARN")
AGENT_ENDPOINT_URL = os.environ.get("AGENT_ENDPOINT_URL")

if not AGENT_RUNTIME_ARN and not AGENT_ENDPOINT_URL:
    raise RuntimeError("Set either AGENT_RUNTIME_ARN (remote) or AGENT_ENDPOINT_URL (local) env var.")

if AGENT_RUNTIME_ARN:
    agent_core_client = boto3.client("bedrock-agentcore", region_name=AWS_REGION)


async def _invoke_local_streaming(payload: bytes, msg: cl.Message) -> str:
    """Stream from the agent container via SSE (local dev)."""
    full_text = ""
    async with aiohttp.ClientSession() as session:
        async with session.post(
            f"{AGENT_ENDPOINT_URL}/invocations",
            data=payload,
            headers={
                "Content-Type": "application/json",
                "Accept": "text/event-stream",
            },
        ) as resp:
            while True:
                raw = await resp.content.readline()
                if not raw:  # EOF — connection closed
                    break
                line = raw.decode("utf-8").strip()
                if not line.startswith("data: "):
                    continue
                data = line[6:]
                if data == "[DONE]":
                    break
                if data.startswith("[ERROR]"):
                    raise RuntimeError(data[8:])
                # Agent emits JSON-encoded strings; unwrap them
                try:
                    chunk = json.loads(data)
                except json.JSONDecodeError:
                    chunk = data
                if isinstance(chunk, str) and chunk:
                    full_text += chunk
                    await msg.stream_token(chunk)
    await msg.update()
    return full_text


async def _invoke_remote_streaming(session_id: str, payload: bytes, msg: cl.Message) -> str:
    """Stream from AgentCore Runtime (production)."""

    def _blocking_invoke():
        return agent_core_client.invoke_agent_runtime(
            agentRuntimeArn=AGENT_RUNTIME_ARN,
            runtimeSessionId=session_id,
            contentType="application/json",
            accept="text/event-stream",
            payload=payload,
        )

    response = await asyncio.to_thread(_blocking_invoke)

    full_text = ""
    body = response["response"]

    def _read_chunks():
        return list(body.iter_chunks())

    raw_chunks = await asyncio.to_thread(_read_chunks)

    for chunk_bytes in raw_chunks:
        for line in chunk_bytes.decode("utf-8").split("\n"):
            line = line.strip()
            if not line.startswith("data: "):
                continue
            data = line[6:]
            if data == "[DONE]":
                continue
            if data.startswith("[ERROR]"):
                raise RuntimeError(data[8:])
            try:
                chunk = json.loads(data)
            except json.JSONDecodeError:
                chunk = data
            if isinstance(chunk, str) and chunk:
                full_text += chunk
                await msg.stream_token(chunk)

    await msg.update()
    return full_text


@cl.on_chat_start
async def on_chat_start():
    """Assign a unique session ID and actor ID when a new chat starts."""
    mode = "remote (AgentCore)" if AGENT_RUNTIME_ARN else f"local ({AGENT_ENDPOINT_URL})"
    greeting_prompt = f"""
    👋 Hello! I am TrianAI 🤖
    I am a demo assistant based on AWS Bedrock AgentCore and Strands Agents
    I can do the following:
    - Answer questions using my knowledge base 📖
    - Generate commit messages 👩‍💻
    - Retrieve and store information in a DynamoDB table 🗃️
    - Remember information across sessions 🧠
    _(Running in mode: {mode})_"""
    # runtimeSessionId must be 33+ characters
    cl.user_session.set("session_id", uuid.uuid4().hex + uuid.uuid4().hex[:4])
    cl.user_session.set("actor_id", f"chainlit-{uuid.uuid4().hex[:8]}")
    cl.user_session.set("chat_history", [])
    await cl.Message(content=greeting_prompt).send()


@cl.on_message
async def on_message(message: cl.Message):
    """Forward the user message (with full conversation history) to the agent and stream the response."""
    session_id = cl.user_session.get("session_id")
    actor_id = cl.user_session.get("actor_id")
    chat_history = cl.user_session.get("chat_history", [])

    # Append the current user message to history before sending
    chat_history.append({"role": "user", "content": [{"text": message.content}]})

    payload = json.dumps({
        "prompt": message.content,
        "session_id": session_id,
        "actor_id": "chainlit-user",  # AgentCore expects a string actor ID; using a fixed value for simplicity
        "messages": chat_history,
    }).encode()

    # Create an empty message to stream tokens into
    msg = cl.Message(content="")
    await msg.send()

    if AGENT_RUNTIME_ARN:
        reply = await _invoke_remote_streaming(session_id, payload, msg)
    else:
        reply = await _invoke_local_streaming(payload, msg)

    # Append the assistant reply to history for the next turn
    chat_history.append({"role": "assistant", "content": [{"text": reply}]})
    cl.user_session.set("chat_history", chat_history)
