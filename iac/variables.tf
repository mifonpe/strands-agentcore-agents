variable "aws_region" {
  description = "AWS region to deploy resources"
  type        = string
  default     = "eu-central-1"
}

variable "project_name" {
  description = "Project name used as prefix for all resource names"
  type        = string
  default     = "trianai"
}

variable "embedding_model_arn" {
  description = "ARN of the Bedrock embedding model for the Knowledge Base"
  type        = string
  # Titan Embed Text v2 — 1024 dimensions (default), float32
  default = "arn:aws:bedrock:eu-central-1::foundation-model/amazon.titan-embed-text-v2:0"
}

variable "agent_model_id" {
  description = "Bedrock model ID used by the agent for inference"
  type        = string
  default     = "eu.anthropic.claude-sonnet-4-6"
}

variable "memory_expiry_days" {
  description = "Number of days before AgentCore Memory events expire"
  type        = number
  default     = 30
}

variable "tags" {
  description = "Common tags applied to all resources"
  type        = map(string)
  default = {
    Project   = "strands-bedrock-agents"
    ManagedBy = "terraform"
  }
}
