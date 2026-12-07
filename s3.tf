# Holds what the instance pulls over the S3 gateway endpoint: the zipped
# runtime, its pinned requirements and its rendered configs. The brain also
# publishes the status page's sections here.
resource "aws_s3_bucket" "this" {
  bucket = "${local.name}-relay-${data.aws_caller_identity.current.account_id}"
  # Everything in it is reproducible from this repository or republished by the
  # brain.
  force_destroy = true

  tags = {
    Name = "${local.name}-relay"
  }
}

resource "aws_s3_bucket_public_access_block" "this" {
  bucket                  = aws_s3_bucket.this.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  bucket = aws_s3_bucket.this.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

data "aws_iam_policy_document" "bucket" {
  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.this.arn, "${aws_s3_bucket.this.arn}/*"]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "this" {
  bucket = aws_s3_bucket.this.id
  policy = data.aws_iam_policy_document.bucket.json

  depends_on = [aws_s3_bucket_public_access_block.this]
}

# Holds the SQLite database Litestream replicates. Unlike the relay bucket, it
# is not reproducible: the replica is the only copy once the instance is gone.
resource "aws_s3_bucket" "data" {
  bucket        = "${local.name}-data-${data.aws_caller_identity.current.account_id}"
  force_destroy = false

  lifecycle {
    prevent_destroy = true
  }

  tags = {
    Name = "${local.name}-data"
  }
}

resource "aws_s3_bucket_versioning" "data" {
  bucket = aws_s3_bucket.data.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "data" {
  bucket = aws_s3_bucket.data.id

  rule {
    id     = "expire-noncurrent"
    status = "Enabled"

    filter {}

    noncurrent_version_expiration {
      noncurrent_days = 7
    }
  }

  # CASE# items in the database keep the corpus; the runs are reports.
  dynamic "rule" {
    for_each = var.review == null ? [] : [1]

    content {
      id     = "expire-review-runs"
      status = "Enabled"

      filter {
        prefix = "review/"
      }

      expiration {
        days = 90
      }
    }
  }

  depends_on = [aws_s3_bucket_versioning.data]
}

resource "aws_s3_bucket_public_access_block" "data" {
  bucket                  = aws_s3_bucket.data.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "data" {
  bucket = aws_s3_bucket.data.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

data "aws_iam_policy_document" "data_bucket" {
  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.data.arn, "${aws_s3_bucket.data.arn}/*"]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "data" {
  bucket = aws_s3_bucket.data.id
  policy = data.aws_iam_policy_document.data_bucket.json

  depends_on = [aws_s3_bucket_public_access_block.data]
}

resource "aws_s3_object" "requirements" {
  bucket       = aws_s3_bucket.this.id
  key          = "relay/requirements.txt"
  content      = var.requirements
  content_type = "text/plain"
}

resource "aws_s3_object" "persona" {
  bucket       = aws_s3_bucket.this.id
  key          = "config/persona.toml"
  content      = var.persona
  content_type = "application/toml"
}

resource "aws_s3_object" "config" {
  bucket       = aws_s3_bucket.this.id
  key          = "config/relay.json"
  content      = local.relay_config
  content_type = "application/json"
}

resource "aws_s3_object" "brain_config" {
  bucket       = aws_s3_bucket.this.id
  key          = "config/brain.json"
  content      = local.brain_config
  content_type = "application/json"
}
