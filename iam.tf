resource "aws_iam_role" "instance" {
  name = "${local.name}-relay"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })

  tags = {
    Name = "${local.name}-relay"
  }
}

# jsonencode, not aws_iam_policy_document, so the mocked test can assert the
# resources.
resource "aws_iam_role_policy" "instance" {
  name = "${local.name}-relay"
  role = aws_iam_role.instance.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      {
        Sid      = "InvokeConverse"
        Effect   = "Allow"
        Action   = "lambda:InvokeFunction"
        Resource = aws_lambda_function.this.arn
      },
      {
        Sid      = "InvokeWeather"
        Effect   = "Allow"
        Action   = "lambda:InvokeFunction"
        Resource = aws_lambda_function.weather.arn
      },
      {
        Sid      = "ReadStatusKey"
        Effect   = "Allow"
        Action   = "ssm:GetParameter"
        Resource = local.status_key_arn
      },
      # One statement over the bucket and its objects: GetBucketLocation and
      # ListBucket apply to the first, the rest to the second. The objects
      # include review/, which the brain reads; the review job writes it.
      {
        Sid      = "ReplicateDatabase"
        Effect   = "Allow"
        Action   = ["s3:GetBucketLocation", "s3:ListBucket", "s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
        Resource = [aws_s3_bucket.data.arn, "${aws_s3_bucket.data.arn}/*"]
      },
      {
        Sid      = "PublishStatus"
        Effect   = "Allow"
        Action   = "s3:PutObject"
        Resource = "${aws_s3_bucket.this.arn}/${local.status_object}"
      },
      {
        Sid      = "ReadRelayBucket"
        Effect   = "Allow"
        Action   = "s3:GetObject"
        Resource = ["${aws_s3_bucket.this.arn}/relay/*", "${aws_s3_bucket.this.arn}/config/*"]
      },
      # Without it a missing key answers 403 instead of 404.
      {
        Sid      = "ListRelayBucket"
        Effect   = "Allow"
        Action   = "s3:ListBucket"
        Resource = aws_s3_bucket.this.arn
      },
      # Built from the literal names: the launch template embeds this policy's
      # dependencies through user_data.
      {
        Sid      = "CompleteLaunchHook"
        Effect   = "Allow"
        Action   = "autoscaling:CompleteLifecycleAction"
        Resource = "arn:${data.aws_partition.current.partition}:autoscaling:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:autoScalingGroup:*:autoScalingGroupName/${local.name}-relay"
      },
      {
        Sid      = "ShipRelayLogs"
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${aws_cloudwatch_log_group.relay.arn}:*"
      },
      {
        Sid       = "PublishSiteUp"
        Effect    = "Allow"
        Action    = "cloudwatch:PutMetricData"
        Resource  = "*"
        Condition = { StringEquals = { "cloudwatch:namespace" = local.name } }
      },
      ],
      # AssociateAddress authorizes against the address, the instance and its
      # network interface.
      var.reverse_dns ? [{
        Sid    = "ClaimElasticIp"
        Effect = "Allow"
        Action = "ec2:AssociateAddress"
        Resource = [
          "arn:${data.aws_partition.current.partition}:ec2:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:elastic-ip/${local.eip_allocation_id}",
          "arn:${data.aws_partition.current.partition}:ec2:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:instance/*",
          "arn:${data.aws_partition.current.partition}:ec2:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:network-interface/*",
        ]
      }] : [],
      [for b in aws_s3_bucket.map : {
        Sid      = "PublishMap"
        Effect   = "Allow"
        Action   = "s3:PutObject"
        Resource = "${b.arn}/map/*"
      }],
    )
  })
}

resource "aws_iam_instance_profile" "instance" {
  name = "${local.name}-relay"
  role = aws_iam_role.instance.name
}

resource "aws_iam_role" "converse" {
  name = "${local.name}-converse"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "lambda.amazonaws.com" }
    }]
  })

  tags = {
    Name = "${local.name}-converse"
  }
}

resource "aws_iam_role_policy" "converse" {
  name = "${local.name}-converse"
  role = aws_iam_role.converse.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [{
        Sid      = "OwnLogs"
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${aws_cloudwatch_log_group.converse.arn}:*"
      }],
      [
        for statement in [
          {
            Sid      = "BedrockInvokeProfile"
            Effect   = "Allow"
            Action   = "bedrock:InvokeModel"
            Resource = values(local.bedrock_profile_arns)
          },
          # The condition limits the region wildcard to calls through these profiles.
          {
            Sid       = "BedrockInvokeProfiledModel"
            Effect    = "Allow"
            Action    = "bedrock:InvokeModel"
            Resource  = distinct(values(local.bedrock_profiled_model_arns))
            Condition = { StringEquals = { "bedrock:InferenceProfileArn" = values(local.bedrock_profile_arns) } }
          },
        ] : statement if length(local.bedrock_profile_arns) > 0
      ],
      [
        for statement in [{
          Sid      = "BedrockInvokeModel"
          Effect   = "Allow"
          Action   = "bedrock:InvokeModel"
          Resource = distinct(values(local.bedrock_direct_model_arns))
        }] : statement if length(local.bedrock_direct_model_arns) > 0
      ],
    )
  })
}

resource "aws_iam_role" "weather" {
  name = "${local.name}-weather"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "lambda.amazonaws.com" }
    }]
  })

  tags = {
    Name = "${local.name}-weather"
  }
}

resource "aws_iam_role_policy" "weather" {
  name = "${local.name}-weather"
  role = aws_iam_role.weather.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid      = "OwnLogs"
      Effect   = "Allow"
      Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
      Resource = "${aws_cloudwatch_log_group.weather.arn}:*"
    }]
  })
}
