# ── ECR Repository ─────────────────────────────────────────────────────────────
# Stores the agent Docker image that AgentCore Runtime will pull
resource "aws_ecr_repository" "agent" {
  name                 = "${var.project_name}-agent"
  image_tag_mutability = "MUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = var.tags
}

# Lifecycle policy: keep only the last 5 images to save storage costs
resource "aws_ecr_lifecycle_policy" "agent" {
  repository = aws_ecr_repository.agent.name

  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep last 5 images"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = 5
      }
      action = { type = "expire" }
    }]
  })
}

# ── S3 Vectors Bucket ──────────────────────────────────────────────────────────
# S3 Vectors is the vector store backend for the Bedrock Knowledge Base.
# It stores the embeddings generated from the data source documents.
resource "aws_s3_bucket" "vectors" {
  bucket = "${var.project_name}-vectors-${data.aws_caller_identity.current.account_id}"
  tags   = var.tags
}

resource "aws_s3_bucket_server_side_encryption_configuration" "vectors" {
  bucket = aws_s3_bucket.vectors.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# S3 Vectors index — stores the vector embeddings for the Knowledge Base
resource "aws_s3vectors_vector_bucket" "kb" {
  vector_bucket_name = "${var.project_name}-kb-vectors"
}

resource "aws_s3vectors_index" "kb" {
  vector_bucket_name = aws_s3vectors_vector_bucket.kb.vector_bucket_name
  index_name         = "${var.project_name}-kb-index"

  # Titan Embed Text v2 default output is 1024 dimensions
  # (256 and 512 are also supported but require explicit model config)
  data_type       = "float32"
  dimension       = 1024
  distance_metric = "cosine"

  metadata_configuration {
    non_filterable_metadata_keys = ["AMAZON_BEDROCK_TEXT"]
  }
}

# ── S3 Data Source Bucket ──────────────────────────────────────────────────────
# Upload your documents here; the Knowledge Base data source will ingest them.
resource "aws_s3_bucket" "data_source" {
  bucket = "${var.project_name}-data-source-${data.aws_caller_identity.current.account_id}"
  tags   = var.tags
}

resource "aws_s3_bucket_server_side_encryption_configuration" "data_source" {
  bucket = aws_s3_bucket.data_source.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# ── Bedrock Knowledge Base ─────────────────────────────────────────────────────
# The Knowledge Base uses Titan Embed Text v2 to embed documents and
# stores the vectors in the S3 Vectors index above.
resource "aws_bedrockagent_knowledge_base" "main" {
  name     = "${var.project_name}-kb"
  role_arn = aws_iam_role.knowledge_base.arn

  knowledge_base_configuration {
    type = "VECTOR"
    vector_knowledge_base_configuration {
      embedding_model_arn = var.embedding_model_arn
    }
  }

  storage_configuration {
    type = "S3_VECTORS"
    s3_vectors_configuration {
      index_arn = aws_s3vectors_index.kb.index_arn
    }
  }

  tags = var.tags

  # Ensure the S3 Vectors IAM policy is attached before CreateKnowledgeBase validates access
  depends_on = [aws_iam_role_policy.knowledge_base]
}

# ── Bedrock Knowledge Base Data Source ────────────────────────────────────────
# Connects the S3 data source bucket to the Knowledge Base.
# After uploading documents to the S3 bucket, trigger a sync to ingest them.
resource "aws_bedrockagent_data_source" "s3" {
  knowledge_base_id = aws_bedrockagent_knowledge_base.main.id
  name              = "${var.project_name}-s3-data-source"

  data_source_configuration {
    type = "S3"
    s3_configuration {
      bucket_arn = aws_s3_bucket.data_source.arn
    }
  }

  # Automatically chunk documents into ~300 token chunks with 20% overlap
  vector_ingestion_configuration {
    chunking_configuration {
      chunking_strategy = "FIXED_SIZE"
      fixed_size_chunking_configuration {
        max_tokens         = 300
        overlap_percentage = 20
      }
    }
  }
}
