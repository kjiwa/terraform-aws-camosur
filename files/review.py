"""Daily review run: restore the Litestream replica, run `camosur review` on it and write
the run to the data bucket.

Ships as the function zip with the instance's camosur.json beside it, whose `review` route,
if any, names the judge. camosur and Litestream come from the instance's hash-locked requirements, so the
job runs the code the brain runs.
"""

import os
import shutil
import subprocess
import sys

import boto3

PACKAGES = "/tmp/packages"
REQUIREMENTS = "/tmp/requirements.txt"
DATABASE = "/tmp/camosur.db"
CONFIG = os.path.join(os.path.dirname(__file__), "camosur.json")
REQUIREMENTS_KEY = "relay/requirements.txt"


def install(relay_bucket: str) -> None:
    shutil.rmtree(PACKAGES, ignore_errors=True)
    boto3.client("s3").download_file(relay_bucket, REQUIREMENTS_KEY, REQUIREMENTS)
    subprocess.run(
        [
            sys.executable,
            "-m",
            "pip",
            "install",
            "--quiet",
            "--no-cache-dir",
            "--require-hashes",
            "--target",
            PACKAGES,
            "-r",
            REQUIREMENTS,
        ],
        check=True,
    )


def restore(data_bucket: str) -> None:
    for path in (DATABASE, f"{DATABASE}-wal", f"{DATABASE}-shm"):
        if os.path.exists(path):
            os.remove(path)
    subprocess.run(
        [
            f"{PACKAGES}/bin/litestream",
            "restore",
            "-o",
            DATABASE,
            f"s3://{data_bucket}/camosur.db",
        ],
        check=True,
        env={**os.environ, "PYTHONPATH": PACKAGES, "HOME": "/tmp"},
    )


def review(data_bucket: str) -> None:
    command = [
        sys.executable,
        "-m",
        "runner.main",
        "review",
        "--db",
        DATABASE,
        "--out",
        f"s3://{data_bucket}",
        "--config",
        CONFIG,
    ]
    subprocess.run(command, check=True, env={**os.environ, "PYTHONPATH": PACKAGES})


def handler(event, context):
    data_bucket = os.environ["DATA_BUCKET"]
    install(os.environ["RELAY_BUCKET"])
    restore(data_bucket)
    review(data_bucket)
