import ast
import io
import re
import sys
import time
from pathlib import Path

import converse
import pytest
from botocore.exceptions import (
    ClientError,
    ConnectTimeoutError,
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


@pytest.fixture(autouse=True)
def sleeps(monkeypatch):
    waited = []
    monkeypatch.setattr(time, "sleep", waited.append)
    return waited


class Scripted:
    """Fails with each outcome in turn, then answers. The last one repeats."""

    def __init__(self, *failures, repeat=False):
        self.failures = list(failures)
        self.repeat = repeat
        self.calls = 0

    def converse(self, **request):
        self.calls += 1
        if not self.failures:
            return RESPONSE
        keep = self.repeat and len(self.failures) == 1
        raise self.failures[0] if keep else self.failures.pop(0)


def client_error(code):
    return ClientError({"Error": {"Code": code, "Message": "m"}}, "Converse")


UNBILLED = [
    client_error("ThrottlingException"),
    client_error("ServiceUnavailableException"),
    client_error("ModelNotReadyException"),
    ConnectTimeoutError(endpoint_url="https://bedrock.example"),
    EndpointConnectionError(endpoint_url="https://bedrock.example"),
]


def test_botocore_retries_are_off():
    assert converse.CLIENT.meta.config.retries["total_max_attempts"] == 1


def test_the_worst_case_ends_inside_the_lambda_timeout():
    """Unbilled failures end within the connect timeout; only the last attempt
    can wait out the read timeout."""
    resource = re.search(
        r'resource "aws_lambda_function" "this" \{.*?\n\}',
        (MODULE.parent.parent / "lambda.tf").read_text(),
        re.DOTALL,
    ).group()
    lambda_timeout = int(re.search(r"timeout\s*=\s*(\d+)", resource).group(1))
    config = converse.CLIENT.meta.config
    backoffs = converse.RETRY_BACKOFF_SECONDS
    worst = (
        len(backoffs) * config.connect_timeout
        + sum(backoffs)
        + config.connect_timeout
        + config.read_timeout
    )
    assert backoffs == (1, 2)
    assert worst < lambda_timeout


def test_a_read_timeout_is_tried_once(monkeypatch, sleeps):
    failure = ReadTimeoutError(endpoint_url="https://bedrock.example")
    bedrock = Scripted(failure, repeat=True)
    monkeypatch.setattr(converse, "CLIENT", bedrock)
    assert handler(request(), None)["error"]["Code"] == "ReadTimeoutError"
    assert (bedrock.calls, sleeps) == (1, [])


@pytest.mark.parametrize("failure", UNBILLED)
def test_an_unbilled_failure_is_retried(monkeypatch, sleeps, failure):
    bedrock = Scripted(failure)
    monkeypatch.setattr(converse, "CLIENT", bedrock)
    assert handler(request(), None) == RESPONSE
    assert (bedrock.calls, sleeps) == (2, [1])


def test_exhausted_throttling_returns_the_error_object(monkeypatch, sleeps):
    bedrock = Scripted(client_error("ThrottlingException"), repeat=True)
    monkeypatch.setattr(converse, "CLIENT", bedrock)
    assert handler(request(), None) == {
        "error": {"Code": "ThrottlingException", "Message": "m"}
    }
    assert (bedrock.calls, sleeps) == (3, [1, 2])


def test_another_client_error_is_tried_once(monkeypatch, sleeps):
    bedrock = Scripted(client_error("ModelTimeoutException"), repeat=True)
    monkeypatch.setattr(converse, "CLIENT", bedrock)
    assert handler(request(), None)["error"]["Code"] == "ModelTimeoutException"
    assert (bedrock.calls, sleeps) == (1, [])


def test_a_botocore_failure_logs_only_its_class(monkeypatch, caplog):
    failure = ParamValidationError(report="secret request text")
    monkeypatch.setattr(converse, "CLIENT", Scripted(failure))
    handler(request(), None)
    logged = [(r.levelname, r.getMessage()) for r in caplog.records]
    assert logged == [("ERROR", "bedrock request failed: ParamValidationError")]
    assert "secret" not in caplog.text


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
