import json

import boto3
import plugin
import pytest
import signing
from moto import mock_aws

BUCKET = "camosur-relay-test"
OBJECT = "status/sections.json"
KEY = b"test-signing-key"
NOW = 1_800_000_000.0  # 2027-01-15 08:00Z, 00:00 in America/Los_Angeles


@pytest.fixture
def key():
    return KEY


@pytest.fixture
def now():
    return NOW


@pytest.fixture(autouse=True)
def aws(monkeypatch):
    for name, value in {
        "AWS_ACCESS_KEY_ID": "test",
        "AWS_SECRET_ACCESS_KEY": "test",
        "AWS_DEFAULT_REGION": "us-west-2",
        "STATUS_KEY_PARAMETER": "/camosur/status-key",
        "STATUS_BUCKET": BUCKET,
        "STATUS_OBJECT": OBJECT,
    }.items():
        monkeypatch.setenv(name, value)
    monkeypatch.setattr(signing, "_key", None)
    monkeypatch.setattr(signing, "_key_loaded_at", 0.0)
    monkeypatch.setattr(plugin.time, "time", lambda: NOW)
    with mock_aws():
        yield


@pytest.fixture
def published():
    boto3.client("s3").create_bucket(
        Bucket=BUCKET,
        CreateBucketConfiguration={"LocationConstraint": "us-west-2"},
    )

    def publish(document):
        boto3.client("s3").put_object(
            Bucket=BUCKET, Key=OBJECT, Body=json.dumps(document).encode()
        )

    return publish


@pytest.fixture
def key_parameter():
    boto3.client("ssm").put_parameter(
        Name="/camosur/status-key",
        Value=KEY.decode() + "\n",
        Type="SecureString",
    )
