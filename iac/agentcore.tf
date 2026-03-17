# ── AgentCore Memory ───────────────────────────────────────────────────────────
# Provides long-term memory for the agent across sessions.
# The Strands AgentCoreMemorySessionManager reads/writes to this memory store.

resource "aws_bedrockagentcore_memory" "memory" {
  name                  = "${replace(var.project_name, "-", "_")}_memory"
  event_expiry_duration = 30
}

# User preference tracking strategy
resource "aws_bedrockagentcore_memory_strategy" "user_pref" {
  name        = "user_preference_strategy"
  memory_id   = aws_bedrockagentcore_memory.memory.id
  type        = "USER_PREFERENCE"
  description = "User preference tracking strategy"
  namespaces  = ["/preferences/{actorId}/"]
}

# Summarization strategy
resource "aws_bedrockagentcore_memory_strategy" "summary" {
  name        = "summary_strategy"
  memory_id   = aws_bedrockagentcore_memory.memory.id
  type        = "SUMMARIZATION"
  description = "Text summarization strategy"
  namespaces  = ["/summaries/{actorId}/{sessionId}/"]
}

# Semantic fact extraction strategy
resource "aws_bedrockagentcore_memory_strategy" "semantic" {
  name        = "semantic_strategy"
  memory_id   = aws_bedrockagentcore_memory.memory.id
  type        = "SEMANTIC"
  description = "Semantic fact extraction strategy"
  namespaces  = ["/facts/{actorId}/"]
}

# ── CloudWatch Log Group ───────────────────────────────────────────────────────
# Captures logs from the AgentCore agent runtime container.
resource "aws_cloudwatch_log_group" "agent_runtime" {
  name              = "/aws/bedrockagentcore/${var.project_name}"
  retention_in_days = 30

  tags = var.tags
}


# ── AgentCore Agent Runtime ────────────────────────────────────────────────────
# Runs the Docker container from ECR as a managed compute environment.
# The container serves /ping (health) and /invocations (agent) on port 8080.
resource "aws_bedrockagentcore_agent_runtime" "main" {
  agent_runtime_name = "${replace(var.project_name, "-", "_")}_runtime"
  description        = "Strands RAG agent runtime"

  agent_runtime_artifact {
    container_configuration {
      container_uri = "${aws_ecr_repository.agent.repository_url}:latest"
    }
  }

  environment_variables = {
    KNOWLEDGE_BASE_ID     = aws_bedrockagent_knowledge_base.main.id
    AGENTCORE_MEMORY_ID   = aws_bedrockagentcore_memory.memory.id
    MODEL_ID              = var.agent_model_id
    AGENTCORE_GATEWAY_URL = "${aws_bedrockagentcore_gateway.main.gateway_url}"
    GUARDRAIL_ID          = aws_bedrock_guardrail.trianai_guardrail.guardrail_id
  }

  # IAM role the runtime container assumes for AWS API calls
  role_arn = aws_iam_role.agentcore_runtime.arn

  network_configuration {
    network_mode = "PUBLIC"
  }

  tags = var.tags

  # Ensure the ECR permissions policy is attached before AgentCore validates the image URI
  depends_on = [aws_iam_role_policy.agentcore_runtime]
}

# ── AgentCore Runtime Endpoint ─────────────────────────────────────────────────
# Creates a network-accessible endpoint for the agent runtime.
# The Gateway Target will route requests to this endpoint.
resource "aws_bedrockagentcore_agent_runtime_endpoint" "main" {
  agent_runtime_id = aws_bedrockagentcore_agent_runtime.main.agent_runtime_id
  name             = "${var.project_name}_endpoint"
  description      = "Endpoint for the Strands RAG agent runtime"
}

# ── AgentCore Gateway ──────────────────────────────────────────────────────────
# The Gateway is the external entry point for the agent.
# It uses AWS IAM authorization — callers must sign requests with SigV4.
resource "aws_bedrockagentcore_gateway" "main" {
  name        = "${var.project_name}-gateway"
  role_arn = aws_iam_role.agentcore_gateway.arn

  # MCP protocol — the gateway exposes an MCP-compatible interface
  protocol_type = "MCP"
  authorizer_type = "AWS_IAM"



  tags = var.tags
}
