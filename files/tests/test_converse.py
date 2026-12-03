import ast
import io
import sys
from pathlib import Path

import converse
import pytest
from botocore.exceptions import ClientError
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
    monkeypatch.setattr(converse.boto3, "client", lambda name, **kwargs: bedrock)
    assert handler(request(), None) == RESPONSE
    assert bedrock.requests == [request()]


def test_the_bedrock_client_retries_throttling_in_standard_mode(monkeypatch):
    made = []
    monkeypatch.setattr(
        converse.boto3,
        "client",
        lambda name, **kwargs: made.append((name, kwargs)) or FakeBedrock(),
    )
    handler(request(), None)
    ((name, kwargs),) = made
    assert name == "bedrock-runtime"
    assert kwargs["config"].retries == {"mode": "standard", "max_attempts": 4}


def test_a_bedrock_error_is_returned_as_its_error_object(monkeypatch):
    monkeypatch.setattr(
        converse.boto3,
        "client",
        lambda name, **kwargs: FakeBedrock("ThrottlingException"),
    )
    assert handler(request(), None) == {
        "error": {"Code": "ThrottlingException", "Message": "m"}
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
    monkeypatch.setattr(converse.boto3, "client", lambda name, **kwargs: bedrock)
    result = handler(bad_event, None)
    assert result["error"]["Code"] == "ValidationException"
    assert bedrock.requests == []


def test_invoke_model_handler_encodes_body_as_base64(monkeypatch):
    bedrock = FakeBedrock()
    monkeypatch.setattr(converse.boto3, "client", lambda name, **kwargs: bedrock)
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
    monkeypatch.setattr(converse.boto3, "client", lambda name, **kwargs: bedrock)
    result = handler(bad_invoke, None)
    assert result["error"]["Code"] == "ValidationException"
    assert bedrock.requests == []
