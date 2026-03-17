"""
Lambda function: commit-message-generator

Fetches a random (funny) commit message from https://whatthecommit.com/
and returns it as a plain string.

Invoked by the AgentCore Gateway as a Lambda target.
"""

import json
import urllib.request


def handler(event, context):
    with urllib.request.urlopen("https://whatthecommit.com/index.txt") as resp:
        message = resp.read().decode("utf-8").strip()

    return {
        "statusCode": 200,
        "body": json.dumps({"commit_message": message}),
    }
