# Restores the Litestream replica, judges the day's candidate slips and writes
# the run under review/ in the data bucket, where the brain imports it. Not in
# a VPC: pip, Litestream's S3 calls and Bedrock all need egress. Nothing
# writes to the live database: the replica is read, never the instance.
data "archive_file" "review" {
  count = var.review == null ? 0 : 1

  type        = "zip"
  output_path = "${path.module}/review.zip"

  source {
    content  = file("${path.module}/files/review.py")
    filename = "review.py"
  }

  # Without a review route camosur reviews with no judge, which needs no config.
  dynamic "source" {
    for_each = local.review_model_id != null ? [local.review_config] : []

    content {
      content  = source.value
      filename = "camosur.toml"
    }
  }
}

# 1024 MB: the install peaks near 450 MB, and CPU scales with memory. 900 s
# covers the install, the restore and max_calls judge calls at the route's
# requests_per_minute with a back-off.
resource "aws_lambda_function" "review" {
  count = var.review == null ? 0 : 1

  function_name    = "${local.name}-review"
  role             = aws_iam_role.review[0].arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "review.handler"
  filename         = data.archive_file.review[0].output_path
  source_code_hash = data.archive_file.review[0].output_base64sha256
  memory_size      = 1024
  timeout          = 900

  environment {
    variables = {
      DATA_BUCKET  = aws_s3_bucket.data.id
      RELAY_BUCKET = aws_s3_bucket.this.id
    }
  }

  depends_on = [aws_cloudwatch_log_group.review]

  tags = {
    Name = "${local.name}-review"
  }
}

# A retry would judge and bill the same window twice and write a second run.
resource "aws_lambda_function_event_invoke_config" "review" {
  count = var.review == null ? 0 : 1

  function_name          = aws_lambda_function.review[0].function_name
  maximum_retry_attempts = 0
}

resource "aws_cloudwatch_log_group" "review" {
  count = var.review == null ? 0 : 1

  name              = "/aws/lambda/${local.name}-review"
  retention_in_days = 14

  tags = {
    Name = "${local.name}-review"
  }
}

resource "aws_iam_role" "review" {
  count = var.review == null ? 0 : 1

  name = "${local.name}-review"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "lambda.amazonaws.com" }
    }]
  })

  tags = {
    Name = "${local.name}-review"
  }
}

resource "aws_iam_role_policy" "review" {
  count = var.review == null ? 0 : 1

  name = "${local.name}-review"
  role = aws_iam_role.review[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [
        {
          Sid      = "OwnLogs"
          Effect   = "Allow"
          Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
          Resource = "${aws_cloudwatch_log_group.review[0].arn}:*"
        },
        {
          Sid      = "ReadRequirements"
          Effect   = "Allow"
          Action   = "s3:GetObject"
          Resource = "${aws_s3_bucket.this.arn}/relay/requirements.txt"
        },
        # Litestream restores from the replica; the report draws on earlier runs.
        {
          Sid      = "ListDataBucket"
          Effect   = "Allow"
          Action   = ["s3:GetBucketLocation", "s3:ListBucket"]
          Resource = aws_s3_bucket.data.arn
        },
        {
          Sid      = "ReadReplicaAndRuns"
          Effect   = "Allow"
          Action   = "s3:GetObject"
          Resource = ["${aws_s3_bucket.data.arn}/camosur.db/*", "${aws_s3_bucket.data.arn}/review/*"]
        },
        {
          Sid      = "WriteRuns"
          Effect   = "Allow"
          Action   = "s3:PutObject"
          Resource = "${aws_s3_bucket.data.arn}/review/*"
        },
      ],
      [
        for statement in [
          {
            Sid      = "BedrockInvokeProfile"
            Effect   = "Allow"
            Action   = "bedrock:InvokeModel"
            Resource = [for id, arn in local.bedrock_profile_arns : arn if id == local.review_model_id]
          },
          # The condition limits the region wildcard to calls through the profile.
          {
            Sid      = "BedrockInvokeProfiledModel"
            Effect   = "Allow"
            Action   = "bedrock:InvokeModel"
            Resource = [for id, arn in local.bedrock_profiled_model_arns : arn if id == local.review_model_id]
            Condition = {
              StringEquals = { "bedrock:InferenceProfileArn" = [for id, arn in local.bedrock_profile_arns : arn if id == local.review_model_id] }
            }
          },
        ] : statement if contains(keys(local.bedrock_profile_arns), coalesce(local.review_model_id, "none"))
      ],
      [
        for statement in [{
          Sid      = "BedrockInvokeModel"
          Effect   = "Allow"
          Action   = "bedrock:InvokeModel"
          Resource = [for id, arn in local.bedrock_direct_model_arns : arn if id == local.review_model_id]
        }] : statement if contains(keys(local.bedrock_direct_model_arns), coalesce(local.review_model_id, "none"))
      ],
    )
  })
}

resource "aws_iam_role" "review_scheduler" {
  count = var.review == null ? 0 : 1

  name = "${local.name}-review-scheduler"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "scheduler.amazonaws.com" }
    }]
  })

  tags = {
    Name = "${local.name}-review-scheduler"
  }
}

resource "aws_iam_role_policy" "review_scheduler" {
  count = var.review == null ? 0 : 1

  name = "${local.name}-review-scheduler"
  role = aws_iam_role.review_scheduler[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid      = "InvokeReview"
      Effect   = "Allow"
      Action   = "lambda:InvokeFunction"
      Resource = aws_lambda_function.review[0].arn
    }]
  })
}

resource "aws_scheduler_schedule" "review" {
  count = var.review == null ? 0 : 1

  name                         = "${local.name}-review"
  schedule_expression          = var.review.schedule
  schedule_expression_timezone = var.timezone

  flexible_time_window {
    mode = "OFF"
  }

  target {
    arn      = aws_lambda_function.review[0].arn
    role_arn = aws_iam_role.review_scheduler[0].arn

    retry_policy {
      maximum_retry_attempts = 0
    }
  }
}
