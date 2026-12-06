import os

# converse.py builds its Bedrock client on import, which needs a region.
os.environ.setdefault("AWS_DEFAULT_REGION", "us-west-2")
