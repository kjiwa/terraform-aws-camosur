"""Bedrock Converse through a Lambda, for a host with no route to Bedrock.

Ships alone as the function zip, so it imports nothing from this repo.
"""

import base64

import boto3
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError

# Both attempts and the backoff between them fit the function's 120 s timeout.
CLIENT_CONFIG = Config(
    connect_timeout=5,
    read_timeout=50,
    retries={"mode": "standard", "total_max_attempts": 2},
)
CLIENT = boto3.client("bedrock-runtime", config=CLIENT_CONFIG)
ALLOWED_KEYS = frozenset(
    {"modelId", "messages", "system", "inferenceConfig", "toolConfig"}
)
INVOKE_ALLOWED_KEYS = frozenset({"action", "modelId", "body", "contentType", "accept"})
MAX_OUTPUT_TOKENS = 8192
MAX_INVOKE_BODY_BYTES = 65536


def _validation_error(message: str) -> dict:
    return {"error": {"Code": "ValidationException", "Message": message}}


def _validate_invoke(event: dict) -> dict | None:
    unknown = sorted(set(event) - INVOKE_ALLOWED_KEYS)
    if unknown:
        return _validation_error(f"unsupported request key: {unknown[0]}")
    model_id = event.get("modelId")
    if not isinstance(model_id, str) or not model_id:
        return _validation_error("modelId must be a non-empty string")
    body = event.get("body")
    if not isinstance(body, str) or len(body.encode("utf-8")) > MAX_INVOKE_BODY_BYTES:
        return _validation_error("body must be a string within size limit")
    return None


def _validate_event(event) -> dict | None:
    if not isinstance(event, dict):
        return _validation_error("event must be a JSON object")
    if event.get("action") == "invoke_model":
        return _validate_invoke(event)
    unknown = sorted(set(event) - ALLOWED_KEYS)
    if unknown:
        return _validation_error(f"unsupported request key: {unknown[0]}")
    if "inferenceConfig" in event:
        inf = event["inferenceConfig"]
        if not isinstance(inf, dict):
            return _validation_error("inferenceConfig must be an object")
        if "maxTokens" in inf:
            max_tokens = inf["maxTokens"]
            if (
                isinstance(max_tokens, bool)
                or not isinstance(max_tokens, int)
                or not (1 <= max_tokens <= MAX_OUTPUT_TOKENS)
            ):
                return _validation_error(
                    f"inferenceConfig.maxTokens must be between 1 and {MAX_OUTPUT_TOKENS}"
                )
    return None


def handler(event, context):
    invalid = _validate_event(event)
    if invalid is not None:
        return invalid
    try:
        if event.get("action") == "invoke_model":
            req = {k: v for k, v in event.items() if k != "action"}
            resp = CLIENT.invoke_model(**req)
            return {
                "body": base64.b64encode(resp["body"].read()).decode("ascii"),
                "contentType": resp.get("contentType", "application/json"),
            }
        return CLIENT.converse(**event)
    except ClientError as error:
        return {"error": error.response["Error"]}
    except BotoCoreError as error:
        # The message can quote the request, so only the class is returned.
        code = type(error).__name__
        return {"error": {"Code": code, "Message": "bedrock request failed"}}
