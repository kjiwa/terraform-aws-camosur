"""Bedrock Converse through a Lambda, for a host with no route to Bedrock.

Ships alone as the function zip, so it imports nothing from this repo.
"""

import base64
import logging
import time

import boto3
from botocore.config import Config
from botocore.exceptions import (
    BotoCoreError,
    ClientError,
    ConnectTimeoutError,
    EndpointConnectionError,
)

# botocore would also retry a read timeout, billing Bedrock twice. Two connect
# timeouts, the backoffs and one full attempt fit the function's 120 s timeout.
CLIENT_CONFIG = Config(
    connect_timeout=3,
    read_timeout=105,
    retries={"total_max_attempts": 1},
)
CLIENT = boto3.client("bedrock-runtime", config=CLIENT_CONFIG)
RETRY_BACKOFF_SECONDS = (1, 2)
# Failures that Bedrock cannot have billed.
UNBILLED_CODES = frozenset(
    {"ThrottlingException", "ServiceUnavailableException", "ModelNotReadyException"}
)
UNSENT_ERRORS = (ConnectTimeoutError, EndpointConnectionError)
LOG = logging.getLogger(__name__)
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


def _call(event: dict) -> dict:
    if event.get("action") != "invoke_model":
        return CLIENT.converse(**event)
    req = {k: v for k, v in event.items() if k != "action"}
    resp = CLIENT.invoke_model(**req)
    return {
        "body": base64.b64encode(resp["body"].read()).decode("ascii"),
        "contentType": resp.get("contentType", "application/json"),
    }


def _unbilled(error: Exception) -> bool:
    if isinstance(error, ClientError):
        return error.response["Error"]["Code"] in UNBILLED_CODES
    return isinstance(error, UNSENT_ERRORS)


def _call_with_retries(event: dict) -> dict:
    for backoff in RETRY_BACKOFF_SECONDS:
        try:
            return _call(event)
        except (BotoCoreError, ClientError) as error:
            if not _unbilled(error):
                raise
        time.sleep(backoff)
    return _call(event)


def handler(event, context):
    invalid = _validate_event(event)
    if invalid is not None:
        return invalid
    try:
        return _call_with_retries(event)
    except ClientError as error:
        return {"error": error.response["Error"]}
    except BotoCoreError as error:
        # The message can quote the request, so only the class leaves here.
        code = type(error).__name__
        LOG.error("bedrock request failed: %s", code)
        return {"error": {"Code": code, "Message": "bedrock request failed"}}
