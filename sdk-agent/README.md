# 🤖 AgentCore Project

This is an example agent to be deployed to Amazon Bedrock AgentCore using the Strands Agents SDK and the agentcore CLI.

---

## 📋 Prerequisites

Install the agentcore CLI:

```bash
npm install -g @aws/agentcore
```

---

## 🚀 Setup & Deployment

### 1. Configure the Agent

Set your AWS credentials and run the agentcore configuration command. When asked for the entrypoint, select the `agent.py` file within the directory.

```bash
export AWS_REGION="<your-region>"
export AWS_PROFILE="<your-profile>"
agentcore
```

Once the setup is ready copy `agent.py`, `__init__.py` and `pyproject.toml` to the `agentcore` directory created by the CLI.

### 2. Package & Deploy

```bash
agentcore package
agentcore deploy
```

---

## 🔐 IAM Permissions

After deploying, you need to update the IAM role used by the agent to allow it to create code interpreter sessions. You can find the role created by agencore in *agentcore/.cli/deployed-state.json*. Add the following statement to the role's policy:

```json
{
    "Sid": "BedrockAgentCoreCodeInterpreterFullAccess",
    "Effect": "Allow",
    "Action": [
        "bedrock-agentcore:CreateCodeInterpreter",
        "bedrock-agentcore:StartCodeInterpreterSession",
        "bedrock-agentcore:InvokeCodeInterpreter",
        "bedrock-agentcore:StopCodeInterpreterSession",
        "bedrock-agentcore:DeleteCodeInterpreter",
        "bedrock-agentcore:ListCodeInterpreters",
        "bedrock-agentcore:GetCodeInterpreter",
        "bedrock-agentcore:GetCodeInterpreterSession",
        "bedrock-agentcore:ListCodeInterpreterSessions"
    ],
    "Resource": "arn:aws:bedrock-agentcore:eu-central-1:aws:code-interpreter/aws.codeinterpreter.v1"
}
```

---

## 🧪 Invoking the Agent

Once the policy is updated, you can invoke the agent via the CLI or through the **AgentCore UI** (recommended for easier readability):

```bash
agentcore invoke '{"prompt": "Calculate the first 15 numbers of fibonacci series"}'
```

---

## 🧹 Cleanup

When you're done testing, remove the agent with:

```bash
agentcore remove all
agentcore deploy
```
