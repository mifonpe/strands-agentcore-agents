"""
Lambda function: kv-store

Provides simple key-value storage backed by DynamoDB.
Supports two operations via the 'action' field in the event:
  - put: stores a key-value pair
  - get: retrieves the value for a key

Expected event payload:
  {
    "action": "put" | "get",
    "key": "<string>",
    "value": "<string>"   # only required for "put"
  }
"""

import json
import os

import boto3

TABLE_NAME = os.environ["TABLE_NAME"]
dynamodb = boto3.resource("dynamodb")
table = dynamodb.Table(TABLE_NAME)


def handler(event, context):
    action = event.get("action")
    key = event.get("key")

    if not action or not key:
        return {"statusCode": 400, "body": json.dumps({"error": "Missing 'action' or 'key'"})}

    if action == "put":
        value = event.get("value")
        if value is None:
            return {"statusCode": 400, "body": json.dumps({"error": "Missing 'value' for put action"})}
        table.put_item(Item={"pk": key, "value": value})
        return {"statusCode": 200, "body": json.dumps({"message": f"Stored key '{key}'"})}

    if action == "get":
        response = table.get_item(Key={"pk": key})
        item = response.get("Item")
        if item is None:
            return {"statusCode": 404, "body": json.dumps({"error": f"Key '{key}' not found"})}
        return {"statusCode": 200, "body": json.dumps({"key": key, "value": item["value"]})}

    return {"statusCode": 400, "body": json.dumps({"error": f"Unknown action '{action}'"})}
