output "ecr_repository_url" {
  description = "ECR repository URL — use this to tag and push the agent Docker image"
  value       = aws_ecr_repository.agent.repository_url
}

output "knowledge_base_id" {
  description = "Bedrock Knowledge Base ID — set as KNOWLEDGE_BASE_ID env var in the container"
  value       = aws_bedrockagent_knowledge_base.main.id
}

output "data_source_bucket" {
  description = "S3 bucket for uploading documents to be ingested into the Knowledge Base"
  value       = aws_s3_bucket.data_source.bucket
}

output "data_source_id" {
  description = "Knowledge Base data source ID — use this to trigger a sync after uploading documents"
  value       = aws_bedrockagent_data_source.s3.data_source_id
}

output "agentcore_memory_id" {
  description = "AgentCore Memory ID — set as AGENTCORE_MEMORY_ID env var in the container"
  value       = aws_bedrockagentcore_memory.memory.id
}

output "agent_runtime_id" {
  description = "AgentCore Agent Runtime ID"
  value       = aws_bedrockagentcore_agent_runtime.main.agent_runtime_id
}

output "agent_runtime_arn" {
  description = "AgentCore Agent Runtime ARN — set as AGENT_RUNTIME_ARN for the Chainlit UI"
  value       = aws_bedrockagentcore_agent_runtime.main.agent_runtime_arn
}

output "agent_runtime_endpoint_arn" {
  description = "AgentCore Runtime Endpoint ARN"
  value       = aws_bedrockagentcore_agent_runtime_endpoint.main.agent_runtime_endpoint_arn
}

output "gateway_id" {
  description = "AgentCore Gateway ID"
  value       = aws_bedrockagentcore_gateway.main.gateway_id
}

output "gateway_url" {
  description = "AgentCore Gateway URL — the public entry point for the agent (IAM auth required)"
  value       = aws_bedrockagentcore_gateway.main.gateway_url
}

output "guardrail" {
  description = "Bedrock Guardrail ID — set as GUARDRAIL_ID env var in the container"
  value       = aws_bedrock_guardrail.trianai_guardrail.guardrail_id
}
