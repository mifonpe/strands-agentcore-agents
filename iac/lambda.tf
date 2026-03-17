# ── Commit Message Lambda ──────────────────────────────────────────────────────
# Fetches a random funny commit message from https://whatthecommit.com/
# and returns it as JSON. Registered as an AgentCore Gateway Lambda target
# so the agent can call it as a tool.

data "archive_file" "commit_message" {
  type        = "zip"
  source_dir  = "${path.module}/src/commit_message"
  output_path = "${path.module}/src/commit_message.zip"
}

resource "aws_iam_role" "commit_message_lambda" {
  name = "${var.project_name}-commit-message-lambda-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })

  tags = var.tags
}

resource "aws_iam_role_policy_attachment" "commit_message_lambda_basic" {
  role       = aws_iam_role.commit_message_lambda.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_lambda_function" "commit_message" {
  function_name    = "${var.project_name}-commit-message"
  role             = aws_iam_role.commit_message_lambda.arn
  filename         = data.archive_file.commit_message.output_path
  source_code_hash = data.archive_file.commit_message.output_base64sha256
  handler          = "handler.handler"
  runtime          = "python3.12"
  timeout          = 10

  tags = var.tags
}

# Allow AgentCore Gateway to invoke the Lambda (resource-based policy on the function)
resource "aws_lambda_permission" "agentcore_gateway" {
  statement_id  = "AllowAgentCoreGatewayInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.commit_message.function_name
  principal     = "bedrock-agentcore.amazonaws.com"
  source_arn    = aws_bedrockagentcore_gateway.main.gateway_arn
}

# ── AgentCore Gateway Lambda Target ───────────────────────────────────────────
# Registers the Lambda as a target for the AgentCore Gateway.
# The agent can invoke this target to get a random commit message.
# depends_on ensures the gateway role policy and Lambda permission are in place
# before AgentCore validates access during CreateGatewayTarget.
# resource "aws_bedrockagentcore_gateway_target" "commit_message" {
#   gateway_identifier = aws_bedrockagentcore_gateway.main.gateway_id
#   name               = "${var.project_name}-commit-message-target"
#   description        = "Returns a random funny commit message from whatthecommit.com"

#   credential_provider_configuration {
#     gateway_iam_role {}
#   }

#   target_configuration {
#     mcp {
#       lambda {
#         lambda_arn = aws_lambda_function.commit_message.arn

#         tool_schema {
#           inline_payload {
#             name        = "get_commit_message"
#             description = "Fetches a random funny commit message from whatthecommit.com"

#             input_schema {
#               type = "object"

#               property {
#                 name     = "invoke"
#                 type     = "boolean"
#                 required = true
#               }
#             }
#           }
#         }
#       }
#     }
#   }

#   depends_on = [
#     aws_lambda_permission.agentcore_gateway,
#     aws_iam_role_policy.agentcore_gateway,
#   ]

#   lifecycle {
#     ignore_changes = all
#   }
# }

# ── KV Store DynamoDB Table ────────────────────────────────────────────────────
resource "aws_dynamodb_table" "kv_store" {
  name         = "${var.project_name}-kv-store"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "pk"

  attribute {
    name = "pk"
    type = "S"
  }

  tags = var.tags
}

# ── KV Store Lambda ────────────────────────────────────────────────────────────
# Provides put/get operations on the DynamoDB table above.
# Registered as an AgentCore Gateway Lambda target.

data "archive_file" "kv_store" {
  type        = "zip"
  source_dir  = "${path.module}/src/kv_store"
  output_path = "${path.module}/src/kv_store.zip"
}

resource "aws_iam_role" "kv_store_lambda" {
  name = "${var.project_name}-kv-store-lambda-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })

  tags = var.tags
}

resource "aws_iam_role_policy_attachment" "kv_store_lambda_basic" {
  role       = aws_iam_role.kv_store_lambda.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy" "kv_store_lambda_dynamo" {
  name = "${var.project_name}-kv-store-dynamo-policy"
  role = aws_iam_role.kv_store_lambda.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "dynamodb:GetItem",
        "dynamodb:PutItem",
      ]
      Resource = aws_dynamodb_table.kv_store.arn
    }]
  })
}

resource "aws_lambda_function" "kv_store" {
  function_name    = "${var.project_name}-kv-store"
  role             = aws_iam_role.kv_store_lambda.arn
  filename         = data.archive_file.kv_store.output_path
  source_code_hash = data.archive_file.kv_store.output_base64sha256
  handler          = "handler.handler"
  runtime          = "python3.12"
  timeout          = 10

  environment {
    variables = {
      TABLE_NAME = aws_dynamodb_table.kv_store.name
    }
  }

  tags = var.tags
}

# Allow AgentCore Gateway to invoke the KV store Lambda (resource-based policy)
resource "aws_lambda_permission" "agentcore_gateway_kv_store" {
  statement_id  = "AllowAgentCoreGatewayInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.kv_store.function_name
  principal     = "bedrock-agentcore.amazonaws.com"
  source_arn    = aws_bedrockagentcore_gateway.main.gateway_arn
}

# # ── AgentCore Gateway KV Store Target ─────────────────────────────────────────
# resource "aws_bedrockagentcore_gateway_target" "kv_store" {
#   gateway_identifier = aws_bedrockagentcore_gateway.main.gateway_id
#   name               = "${var.project_name}-kv-store-target"
#   description        = "Stores and retrieves key-value pairs from DynamoDB"

#   credential_provider_configuration {
#     gateway_iam_role {}
#   }

#   target_configuration {
#     mcp {
#       lambda {
#         lambda_arn = aws_lambda_function.kv_store.arn

#         tool_schema {
#           inline_payload {
#             name        = "kv_store"
#             description = "Store or retrieve a key-value pair in DynamoDB. Use action='put' with key and value to store, or action='get' with key to retrieve."

#             input_schema {
#               type = "object"

#               property {
#                 name     = "action"
#                 type     = "string"
#                 required = true
#               }

#               property {
#                 name     = "key"
#                 type     = "string"
#                 required = true
#               }

#               property {
#                 name = "value"
#                 type = "string"
#               }
#             }
#           }
#         }
#       }
#     }
#   }

#   depends_on = [
#     aws_lambda_permission.agentcore_gateway_kv_store,
#     aws_iam_role_policy.agentcore_gateway,
#   ]

#   lifecycle {
#     ignore_changes = all
#   }
# }
