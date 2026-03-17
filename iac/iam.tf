locals {
  account_id      = data.aws_caller_identity.current.account_id
  region          = data.aws_region.current.region
  base_model_id   = replace(var.agent_model_id, "/^[a-z]{2}\\./", "")
}

# ── AgentCore Runtime Role ─────────────────────────────────────────────────────
# Assumed by the agent container running inside AgentCore Runtime.
# Needs permissions to call Bedrock (model + KB) and AgentCore Memory.
resource "aws_iam_role" "agentcore_runtime" {
  name = "${var.project_name}-runtime-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "bedrock-agentcore.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })

  tags = var.tags
}

resource "aws_iam_role_policy" "agentcore_runtime" {
  name = "${var.project_name}-runtime-policy"
  role = aws_iam_role.agentcore_runtime.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      # Pull container image from ECR
      {
        Effect = "Allow"
        Action = [
          "ecr:GetAuthorizationToken",
          "ecr:BatchGetImage",
          "ecr:GetDownloadUrlForLayer",
        ]
        Resource = "*"
      },
      # Invoke Bedrock models (Claude Sonnet 4.6)
      # The cross-region inference profile (eu.*) routes to the underlying foundation model.
      # Both ARNs are needed: the inference profile for the runtime call, and the foundation
      # model ARNs for each EU region that the profile may route to.
      {
        Effect = "Allow"
        Action = [
          "bedrock:InvokeModel",
          "bedrock:InvokeModelWithResponseStream",
        ]
        Resource = [
          "arn:aws:bedrock:${local.region}:${local.account_id}:inference-profile/${var.agent_model_id}",
          "arn:aws:bedrock:eu-central-1::foundation-model/${local.base_model_id}",
          "arn:aws:bedrock:eu-north-1::foundation-model/${local.base_model_id}",
          "arn:aws:bedrock:eu-south-1::foundation-model/${local.base_model_id}",
          "arn:aws:bedrock:eu-south-2::foundation-model/${local.base_model_id}",
          "arn:aws:bedrock:eu-west-1::foundation-model/${local.base_model_id}",
          "arn:aws:bedrock:eu-west-2::foundation-model/${local.base_model_id}",
          "arn:aws:bedrock:eu-west-3::foundation-model/${local.base_model_id}",
        ]
      },
      # Apply Bedrock Guardrails during model invocations
      {
        Effect   = "Allow"
        Action   = ["bedrock:ApplyGuardrail"]
        Resource = aws_bedrock_guardrail.trianai_guardrail.guardrail_arn
      },
      # Retrieve from the Knowledge Base
      {
        Effect   = "Allow"
        Action   = ["bedrock:Retrieve"]
        Resource = aws_bedrockagent_knowledge_base.main.arn
      },
      # Read/write AgentCore Memory
      {
        Effect = "Allow"
        Action = [
          "bedrock-agentcore:GetMemory",
          "bedrock-agentcore:CreateEvent",
          "bedrock-agentcore:ListEvents",
          "bedrock-agentcore:RetrieveMemoryRecords",
        ]
        Resource = aws_bedrockagentcore_memory.memory.arn
      },
      # Invoke AgentCore Gateway (for MCP tool calls)
      {
        Effect   = "Allow"
        Action   = ["bedrock-agentcore:InvokeGateway"]
        Resource = aws_bedrockagentcore_gateway.main.gateway_arn
      },
      # Write logs to CloudWatch
      {
        Effect = "Allow"
        Action = [
          "logs:CreateLogGroup",
          "logs:CreateLogStream",
          "logs:PutLogEvents",
        ]
        Resource = "arn:aws:logs:${local.region}:${local.account_id}:log-group:/aws/bedrock-agentcore/*"
      },
      # Send traces to X-Ray (required by AWS OTEL distro)
      {
        Effect   = "Allow"
        Action   = [
          "xray:PutTraceSegments",
          "xray:PutTelemetryRecords",
          "xray:GetSamplingRules",
          "xray:GetSamplingTargets",
        ]
        Resource = "*"
      },
    ]
  })
}

# ── Knowledge Base Role ────────────────────────────────────────────────────────
# Assumed by the Bedrock Knowledge Base service to:
# - Read documents from the S3 data source bucket
# - Write/query vectors in the S3 Vectors index
# - Call the embedding model (Titan Embed Text v2)
resource "aws_iam_role" "knowledge_base" {
  name = "${var.project_name}-kb-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "bedrock.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = {
        StringEquals = {
          "aws:SourceAccount" = local.account_id
        }
      }
    }]
  })

  tags = var.tags
}

resource "aws_iam_role_policy" "knowledge_base" {
  name = "${var.project_name}-kb-policy"
  role = aws_iam_role.knowledge_base.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      # Read documents from the S3 data source bucket
      {
        Effect = "Allow"
        Action = [
          "s3:GetObject",
          "s3:ListBucket",
        ]
        Resource = [
          aws_s3_bucket.data_source.arn,
          "${aws_s3_bucket.data_source.arn}/*",
        ]
      },
      # Read/write vectors in the S3 Vectors index
      {
        Effect = "Allow"
        Action = [
          "s3vectors:GetIndex",
          "s3vectors:GetVectors",
          "s3vectors:PutVectors",
          "s3vectors:QueryVectors",
          "s3vectors:DeleteVectors",
          "s3vectors:ListVectors",
        ]
        Resource = aws_s3vectors_index.kb.index_arn
      },
      # Invoke the embedding model to generate vectors
      {
        Effect   = "Allow"
        Action   = ["bedrock:InvokeModel"]
        Resource = var.embedding_model_arn
      },
    ]
  })
}

# ── AgentCore Memory Role ──────────────────────────────────────────────────────
# Assumed by AgentCore Memory to invoke Bedrock models for summarization.
resource "aws_iam_role" "agentcore_memory" {
  name = "${var.project_name}-memory-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "bedrock-agentcore.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })

  tags = var.tags
}

# AWS managed policy that grants AgentCore Memory the Bedrock model invocation permissions it needs
resource "aws_iam_role_policy_attachment" "agentcore_memory" {
  role       = aws_iam_role.agentcore_memory.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonBedrockAgentCoreMemoryBedrockModelInferenceExecutionRolePolicy"
}

# ── AgentCore Gateway Role ─────────────────────────────────────────────────────
# Assumed by the AgentCore Gateway to invoke the agent runtime endpoint.
resource "aws_iam_role" "agentcore_gateway" {
  name = "${var.project_name}-gateway-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "bedrock-agentcore.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })

  tags = var.tags
}

resource "aws_iam_role_policy" "agentcore_gateway" {
  name = "${var.project_name}-gateway-policy"
  role = aws_iam_role.agentcore_gateway.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["bedrock-agentcore:InvokeAgentRuntime"]
        Resource = aws_bedrockagentcore_agent_runtime_endpoint.main.agent_runtime_endpoint_arn
      },
      {
        Effect = "Allow"
        Action = ["lambda:InvokeFunction"]
        Resource = [
          aws_lambda_function.commit_message.arn,
          aws_lambda_function.kv_store.arn,
        ]
      },
    ]
  })
}
