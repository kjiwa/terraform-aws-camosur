resource "aws_s3_bucket" "map" {
  count         = var.map.enabled ? 1 : 0
  bucket        = "${local.name}-map-${data.aws_caller_identity.current.account_id}"
  force_destroy = true

  tags = {
    Name = "${local.name}-map"
  }
}

resource "aws_s3_bucket_public_access_block" "map" {
  count  = var.map.enabled ? 1 : 0
  bucket = aws_s3_bucket.map[0].id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "map" {
  count  = var.map.enabled ? 1 : 0
  bucket = aws_s3_bucket.map[0].id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_cloudfront_origin_access_control" "map" {
  count                             = var.map.enabled ? 1 : 0
  name                              = "${local.name}-map"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

data "aws_iam_policy_document" "map_bucket" {
  count = var.map.enabled ? 1 : 0

  statement {
    sid       = "AllowCloudFrontRead"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.map[0].arn}/map/*"]

    principals {
      type        = "Service"
      identifiers = ["cloudfront.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "AWS:SourceArn"
      values   = [aws_cloudfront_distribution.this.arn]
    }
  }

  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.map[0].arn, "${aws_s3_bucket.map[0].arn}/*"]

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

resource "aws_s3_bucket_policy" "map" {
  count  = var.map.enabled ? 1 : 0
  bucket = aws_s3_bucket.map[0].id
  policy = data.aws_iam_policy_document.map_bucket[0].json
}
