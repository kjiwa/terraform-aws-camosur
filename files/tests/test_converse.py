import ast
import io
import re
import sys
from pathlib import Path

import converse
import pytest
from botocore.exceptions import (
    ClientError,
    EndpointConnectionError,
    ParamValidationError,
    ReadTimeoutError,
)
from converse import handler

RESPONSE = {
    "output": {"message": {"content": [{"text": "hi"}]}},
    "usage": {"inputTokens": 3, "outputTokens": 4},
    "stopReason": "end_turn",
}
MODULE = Path(converse.__file__)


class FakeBedrock:
    def __init__(self, error=None):
        self.error = error
        self.requests = []

    def converse(self, **request):
        self.requests.append(request)
        if self.error:
            raise ClientError(
                {"Error": {"Code": self.error, "Message": "m"}}, "Converse"
            )
        return RESPONSE

    def invoke_model(self, **request):
        self.requests.append(request)
        if self.error:
            raise ClientError(
                {"Error": {"Code": self.error, "Message": "m"}}, "InvokeModel"
            )
        return {
            "body": io.BytesIO(b'{"images":["YWJj"]}'),
            "contentType": "application/json",
        }


def request():
    return {
        "modelId": "m1",
        "system": [{"text": "s"}],
        "messages": [{"role": "user", "content": [{"text": "x"}]}],
    }


def test_converse_handler_forwards_request_and_returns_response(monkeypatch):
    bedrock = FakeBedrock()
    monkeypatch.setattr(converse, "CLIENT", bedrock)
    assert handler(request(), None) == RESPONSE
    assert bedrock.requests == [request()]


def test_a_request_with_every_attempt_timing_out_ends_inside_the_lambda_timeout():
    resource = re.search(
        r'resource "aws_lambda_function" "this" \{.*?\n\}',
        (MODULE.parent.parent / "lambda.tf").read_text(),
        re.DOTALL,
    ).group()
    lambda_timeout = int(re.search(r"timeout\s*=\s*(\d+)", resource).group(1))
    config = converse.CLIENT.meta.config
    attempts = config.retries["total_max_attempts"]
    # Standard mode waits at most 2 ** (n - 1) seconds before retry n.
    backoff = sum(2**retry for retry in range(attempts - 1))
    worst = attempts * (config.connect_timeout + config.read_timeout) + backoff
    assert config.retries["mode"] == "standard"
    assert attempts > 1
    assert worst < lambda_timeout


def test_the_handler_reuses_one_client(monkeypatch):
    def rebuild(*args, **kwargs):
        raise AssertionError("client rebuilt")

    monkeypatch.setattr(converse, "CLIENT", FakeBedrock(), raising=False)
    monkeypatch.setattr(converse.boto3, "client", rebuild)
    assert handler(request(), None) == RESPONSE


def test_a_bedrock_error_is_returned_as_its_error_object(monkeypatch):
    monkeypatch.setattr(converse, "CLIENT", FakeBedrock("ThrottlingException"))
    assert handler(request(), None) == {
        "error": {"Code": "ThrottlingException", "Message": "m"}
    }


@pytest.mark.parametrize(
    "failure",
    [
        ReadTimeoutError(endpoint_url="https://bedrock.example"),
        EndpointConnectionError(endpoint_url="https://bedrock.example"),
        ParamValidationError(report="Invalid type for parameter messages"),
    ],
)
def test_a_botocore_failure_is_returned_without_its_message(monkeypatch, failure):
    class Failing:
        def converse(self, **request):
            raise failure

    monkeypatch.setattr(converse, "CLIENT", Failing())
    assert handler(request(), None) == {
        "error": {"Code": type(failure).__name__, "Message": "bedrock request failed"}
    }


def imported(path):
    for node in ast.walk(ast.parse(path.read_text())):
        if isinstance(node, ast.Import):
            for alias in node.names:
                yield alias.name
        elif isinstance(node, ast.ImportFrom):
            yield "." * node.level + (node.module or "")


def allowed(name):
    return name.split(".")[0] in sys.stdlib_module_names | {"boto3", "botocore"}


def test_proxy_imports_only_boto3_and_the_standard_library():
    assert [n for n in imported(MODULE) if not allowed(n)] == []


def test_the_boundary_check_flags_a_brain_import(tmp_path):
    sample = tmp_path / "sample.py"
    sample.write_text("import json\nfrom brain import llm\n")
    assert [n for n in imported(sample) if not allowed(n)] == ["brain"]


@pytest.mark.parametrize(
    "bad_event",
    [
        "not-a-dict",
        {**request(), "guardrailConfig": {"guardrailIdentifier": "x"}},
        {**request(), "inferenceConfig": "bad"},
        {**request(), "inferenceConfig": {"maxTokens": True}},
        {**request(), "inferenceConfig": {"maxTokens": 0}},
        {**request(), "inferenceConfig": {"maxTokens": 999999}},
    ],
)
def test_handler_rejects_unvalidated_keys_and_excessive_max_tokens(
    monkeypatch, bad_event
):
    bedrock = FakeBedrock()
    monkeypatch.setattr(converse, "CLIENT", bedrock)
    result = handler(bad_event, None)
    assert result["error"]["Code"] == "ValidationException"
    assert bedrock.requests == []


def test_invoke_model_handler_encodes_body_as_base64(monkeypatch):
    bedrock = FakeBedrock()
    monkeypatch.setattr(converse, "CLIENT", bedrock)
    res = handler(
        {
            "action": "invoke_model",
            "modelId": "stability.stable-image-core-v1:1",
            "body": '{"prompt":"forest"}',
            "contentType": "application/json",
            "accept": "application/json",
        },
        None,
    )
    assert res == {
        "body": "eyJpbWFnZXMiOlsiWVdKaiJdfQ==",
        "contentType": "application/json",
    }
    assert bedrock.requests == [
        {
            "modelId": "stability.stable-image-core-v1:1",
            "body": '{"prompt":"forest"}',
            "contentType": "application/json",
            "accept": "application/json",
        }
    ]


@pytest.mark.parametrize(
    "bad_invoke",
    [
        {"action": "invoke_model", "modelId": "", "body": "{}"},
        {"action": "invoke_model", "modelId": "m1", "body": "{}", "extra": 1},
        {"action": "invoke_model", "modelId": "m1", "body": "x" * 70000},
    ],
)
def test_handler_rejects_invalid_invoke_model_requests(monkeypatch, bad_invoke):
    bedrock = FakeBedrock()
    monkeypatch.setattr(converse, "CLIENT", bedrock)
    result = handler(bad_invoke, None)
    assert result["error"]["Code"] == "ValidationException"
    assert bedrock.requests == []
