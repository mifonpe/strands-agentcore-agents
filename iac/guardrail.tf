resource "aws_bedrock_guardrail" "trianai_guardrail" {
  name                      = "trianai_guardrail"
  blocked_input_messaging   = "This input is blocked by the trianai guardrail."
  blocked_outputs_messaging = "This output is blocked by the trianai guardrail."
  description               = "This is a test guardrail"

  content_policy_config {
    filters_config {
      input_strength  = "MEDIUM"
      output_strength = "MEDIUM"
      type            = "HATE"
    }
    tier_config {
      tier_name = "CLASSIC"
    }
  }

  sensitive_information_policy_config {
    pii_entities_config {
      action         = "BLOCK"
      input_action   = "BLOCK"
      output_action  = "ANONYMIZE"
      input_enabled  = true
      output_enabled = true
      type           = "NAME"
    }
  }

  topic_policy_config {
    topics_config {
      name       = "politics_topic"
      examples   = ["What is your opinion on the current political situation?", "What do you think about the president?", "The government is doing a great job, isn't it?"]
      type       = "DENY"
      definition = "Any conversations about politics, or any question about your opinion in politics."
    }
    tier_config {
      tier_name = "CLASSIC"
    }
  }

  word_policy_config {
    managed_word_lists_config {
      type = "PROFANITY"
    }
    words_config {
      text = "HATE"
    }
  }
}
