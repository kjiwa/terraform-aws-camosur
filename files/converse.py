"""Bedrock Converse through a Lambda, for a host with no route to Bedrock.

Ships alone as the function zip, so it imports nothing from this repo.
"""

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
MAX_OUTPUT_TOKENS = 8192


def _validation_error(message: str) -> dict:
    return {"error": {"Code": "ValidationException", "Message": message}}


def _validate_event(event) -> dict | None:
    if not isinstance(event, dict):
        return _validation_error("event must be a JSON object")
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


def _unbilled(error: Exception) -> bool:
    if isinstance(error, ClientError):
        return error.response["Error"]["Code"] in UNBILLED_CODES
    return isinstance(error, UNSENT_ERRORS)


def _call_with_retries(event: dict) -> dict:
    for backoff in RETRY_BACKOFF_SECONDS:
        try:
            return CLIENT.converse(**event)
        except (BotoCoreError, ClientError) as error:
            if not _unbilled(error):
                raise
        time.sleep(backoff)
    return CLIENT.converse(**event)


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
