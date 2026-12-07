mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012", arn = "arn:aws:iam::123456789012:user/test" }
  }
  mock_data "aws_region" {
    defaults = { region = "us-west-2", name = "us-west-2" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_availability_zones" {
    defaults = { names = ["us-west-2a", "us-west-2b"] }
  }
  mock_data "aws_ssm_parameter" {
    defaults = { value = "ami-0123456789abcdef0", insecure_value = "ami-0123456789abcdef0" }
  }
  mock_data "aws_ec2_managed_prefix_list" {
    defaults = { id = "pl-0123456789abcdef0" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_route53_zone" {
    defaults = { zone_id = "Z0123456789ABCDEFGHIJ" }
  }
}

mock_provider "aws" {
  alias = "us_east_1"
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012", arn = "arn:aws:iam::123456789012:user/test" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_route53_zone" {
    defaults = { zone_id = "Z0123456789ABCDEFGHIJ" }
  }
}

mock_provider "archive" {}

# Computed at apply; the DNS validation records and the distribution embed them.
override_resource {
  target          = aws_acm_certificate.this
  override_during = plan
  values = {
    arn = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000"
    domain_validation_options = [
      { domain_name = "example.com", resource_record_name = "_a.example.com.", resource_record_type = "CNAME", resource_record_value = "a.acm.example." },
    ]
  }
}

override_resource {
  target          = aws_cloudfront_response_headers_policy.this
  override_during = plan
  values          = { id = "00000000-0000-0000-0000-000000000001" }
}

override_resource {
  target          = aws_security_group.eice
  override_during = plan
  values          = { id = "sg-0123456789abcdef0" }
}

# Computed at apply; the IAM policies embed them.
override_resource {
  target          = aws_cloudwatch_log_group.converse
  override_during = plan
  values          = { arn = "arn:aws:logs:us-west-2:123456789012:log-group:/aws/lambda/camosur-converse" }
}

override_resource {
  target          = aws_lambda_function.this
  override_during = plan
  values          = { arn = "arn:aws:lambda:us-west-2:123456789012:function:camosur-converse" }
}

override_resource {
  target          = aws_cloudwatch_log_group.weather
  override_during = plan
  values          = { arn = "arn:aws:logs:us-west-2:123456789012:log-group:/aws/lambda/camosur-weather" }
}

override_resource {
  target          = aws_lambda_function.weather
  override_during = plan
  values = {
    arn           = "arn:aws:lambda:us-west-2:123456789012:function:camosur-weather"
    function_name = "camosur-weather"
  }
}

override_resource {
  target          = aws_s3_bucket.this
  override_during = plan
  values = {
    id  = "camosur-relay-123456789012"
    arn = "arn:aws:s3:::camosur-relay-123456789012"
  }
}

override_resource {
  target          = aws_s3_bucket.data
  override_during = plan
  values = {
    id  = "camosur-data-123456789012"
    arn = "arn:aws:s3:::camosur-data-123456789012"
  }
}

variables {
  alarm_topic_arn = "arn:aws:sns:us-west-2:123456789012:audit"
  requirements    = "camosur[bedrock]==0.13.0\n"
  persona         = "name = \"camosur\"\n"
  alert_email     = "ops@example.com"
  domain_name     = "example.com"

  config = {
    timezone = "America/Los_Angeles"
    networks = {
      efnet = {
        servers     = [{ host = "irc.example.net" }]
        nicks       = ["relay", "relay_"]
        owner_masks = ["*!*op@example.net"]
      }
    }
    routes = {
      banter = "us.amazon.nova-pro-v1:0"
      guard  = "us.amazon.nova-lite-v1:0"
    }
  }
}


# Computed at apply; the IAM policies and the schedule embed them.
override_resource {
  target          = aws_cloudwatch_log_group.review
  override_during = plan
  values          = { arn = "arn:aws:logs:us-west-2:123456789012:log-group:/aws/lambda/camosur-review" }
}

override_resource {
  target          = aws_lambda_function.review
  override_during = plan
  values = {
    arn           = "arn:aws:lambda:us-west-2:123456789012:function:camosur-review"
    function_name = "camosur-review"
  }
}

override_resource {
  target          = aws_iam_role.review
  override_during = plan
  values          = { arn = "arn:aws:iam::123456789012:role/camosur-review", id = "camosur-review" }
}

override_resource {
  target          = aws_iam_role.review_scheduler
  override_during = plan
  values          = { arn = "arn:aws:iam::123456789012:role/camosur-review-scheduler", id = "camosur-review-scheduler" }
}

override_resource {
  target          = aws_cloudwatch_log_group.review_page
  override_during = plan
  values          = { arn = "arn:aws:logs:us-west-2:123456789012:log-group:/aws/lambda/camosur-review-page" }
}

override_resource {
  target          = aws_lambda_function.review_page
  override_during = plan
  values = {
    arn           = "arn:aws:lambda:us-west-2:123456789012:function:camosur-review-page"
    function_name = "camosur-review-page"
  }
}

override_resource {
  target          = aws_lambda_function_url.review_page
  override_during = plan
  values          = { function_url = "https://abcdefghij.lambda-url.us-west-2.on.aws/" }
}

override_resource {
  target          = aws_iam_role.review_page
  override_during = plan
  values          = { arn = "arn:aws:iam::123456789012:role/camosur-review-page", id = "camosur-review-page" }
}

run "no_review_creates_nothing" {
  command = plan

  assert {
    condition     = length(aws_lambda_function.review) + length(aws_scheduler_schedule.review) + length(aws_iam_role.review) + length(aws_iam_role.review_scheduler) + length(aws_cloudwatch_log_group.review) + length(data.archive_file.review) == 0
    error_message = "Without review_schedule no review resource exists."
  }

  assert {
    condition     = length(aws_lambda_function.review_page) + length(aws_lambda_function_url.review_page) + length(aws_lambda_permission.review_page) + length(aws_lambda_permission.review_page_invoke_function) + length(aws_cloudfront_origin_access_control.review_page) + length(aws_cloudfront_origin_request_policy.review_page) + length(aws_cloudfront_response_headers_policy.review_page) + length(aws_iam_role.review_page) + length(aws_cloudwatch_log_group.review_page) + length(data.archive_file.review_page) == 0
    error_message = "Without review_schedule no review page resource exists."
  }

  assert {
    condition     = length([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "review-page"]) == 0 && length([for behavior in aws_cloudfront_distribution.this.ordered_cache_behavior : behavior if behavior.path_pattern == "/review/*"]) == 0
    error_message = "Without review_schedule the distribution has no review origin or behavior."
  }

  assert {
    condition     = length(aws_s3_bucket_lifecycle_configuration.data.rule) == 1
    error_message = "The data bucket keeps only the noncurrent-version rule."
  }

  assert {
    condition     = toset(keys(aws_cloudwatch_metric_alarm.proxy_failures)) == toset(["converse-errors", "converse-throttles", "weather-errors", "weather-throttles"])
    error_message = "No review alarm exists."
  }
}

run "review_is_wired_to_the_schedule_and_the_config" {
  command = plan
  variables {
    review_schedule = "cron(45 4 * * ? *)"
    config = {
      timezone = "America/Los_Angeles"
      networks = { efnet = { servers = ["irc.example.net"] } }
      routes = {
        banter = "us.amazon.nova-pro-v1:0"
        review = "us.anthropic.claude-sonnet-4-6"
      }
      review = { checks_per_day = 5 }
    }
  }

  assert {
    condition     = aws_scheduler_schedule.review[0].schedule_expression == "cron(45 4 * * ? *)" && aws_scheduler_schedule.review[0].schedule_expression_timezone == "America/Los_Angeles" && aws_scheduler_schedule.review[0].target[0].arn == "arn:aws:lambda:us-west-2:123456789012:function:camosur-review"
    error_message = "The schedule runs in config.timezone and targets the review function."
  }

  assert {
    condition     = aws_lambda_function.review[0].handler == "review.handler" && aws_lambda_function.review[0].memory_size == 1024 && aws_lambda_function.review[0].timeout == 900 && toset(aws_lambda_function.review[0].architectures) == toset(["arm64"]) && aws_lambda_function.review[0].environment[0].variables["DATA_BUCKET"] == "camosur-data-123456789012" && aws_lambda_function.review[0].environment[0].variables["RELAY_BUCKET"] == "camosur-relay-123456789012"
    error_message = "The review function runs review.handler on arm64 outside a VPC with the two buckets in its environment."
  }

  assert {
    condition     = length(aws_lambda_function.review[0].vpc_config) == 0 && aws_lambda_function_event_invoke_config.review[0].maximum_retry_attempts == 0
    error_message = "The function is outside the VPC and never retries."
  }

  assert {
    condition     = toset([for source in data.archive_file.review[0].source : source.filename]) == toset(["review.py", "camosur.json"]) && one([for source in data.archive_file.review[0].source : source.content if source.filename == "camosur.json"]) == aws_s3_object.config.content
    error_message = "The job gets the same camosur.json as the instance."
  }

  assert {
    condition     = alltrue([for s in jsondecode(aws_iam_role_policy.review[0].policy).Statement : s.Sid != "WriteRuns" || (s.Action == "s3:PutObject" && s.Resource == "arn:aws:s3:::camosur-data-123456789012/review/*")])
    error_message = "The job writes only under review/."
  }

  assert {
    condition     = toset([for s in jsondecode(aws_iam_role_policy.review[0].policy).Statement : s.Sid]) == toset(["OwnLogs", "ReadRequirements", "ListDataBucket", "ReadReplicaAndRuns", "WriteRuns", "InvokeConverse"]) && one([for s in jsondecode(aws_iam_role_policy.review[0].policy).Statement : s.Resource if s.Sid == "InvokeConverse"]) == "arn:aws:lambda:us-west-2:123456789012:function:camosur-converse"
    error_message = "The review role holds the logs, the lock, the replica and runs, and the proxy, and nothing else."
  }

  assert {
    condition     = anytrue([for rule in aws_s3_bucket_lifecycle_configuration.data.rule : rule.id == "expire-review-runs" && one(rule.filter).prefix == "review/" && one(rule.expiration).days == 90])
    error_message = "Runs under review/ expire after 90 days."
  }

  assert {
    condition     = contains(keys(aws_cloudwatch_metric_alarm.proxy_failures), "review-errors") && aws_cloudwatch_metric_alarm.proxy_failures["review-errors"].dimensions.FunctionName == "camosur-review"
    error_message = "A failed run reaches the alarm topic."
  }
}

run "review_page_is_served_through_cloudfront" {
  command = plan
  variables {
    review_schedule = "rate(1 day)"
  }

  assert {
    condition     = aws_lambda_function.review_page[0].handler == "review_page.handler" && aws_lambda_function.review_page[0].memory_size == 128 && aws_lambda_function.review_page[0].runtime == "python3.13" && toset(aws_lambda_function.review_page[0].architectures) == toset(["arm64"]) && aws_lambda_function.review_page[0].environment[0].variables["DATA_BUCKET"] == "camosur-data-123456789012" && aws_lambda_function.review_page[0].environment[0].variables["STATUS_KEY_PARAMETER"] == "/camosur/status-key"
    error_message = "The page function runs review_page.handler on arm64 with the data bucket and the status key parameter."
  }

  assert {
    condition     = toset([for source in data.archive_file.review_page[0].source : source.filename]) == toset(["review_page.py", "signing.py"])
    error_message = "The page zip holds the handler and the signing module."
  }

  assert {
    condition     = aws_lambda_function_url.review_page[0].authorization_type == "AWS_IAM" && aws_cloudfront_origin_access_control.review_page[0].origin_access_control_origin_type == "lambda" && aws_lambda_permission.review_page[0].action == "lambda:InvokeFunctionUrl" && aws_lambda_permission.review_page[0].function_url_auth_type == "AWS_IAM" && aws_lambda_permission.review_page_invoke_function[0].action == "lambda:InvokeFunction" && aws_lambda_permission.review_page[0].principal == "cloudfront.amazonaws.com"
    error_message = "The function URL is IAM-authorized and CloudFront reaches it through OAC with both grants."
  }

  assert {
    condition     = toset([for s in jsondecode(aws_iam_role_policy.review_page[0].policy).Statement : s.Sid]) == toset(["OwnLogs", "ReadStatusKey", "ReadReports", "ListReports", "WriteAnswers"]) && alltrue([for s in jsondecode(aws_iam_role_policy.review_page[0].policy).Statement : s.Sid != "ReadReports" || (s.Action == "s3:GetObject" && s.Resource == "arn:aws:s3:::camosur-data-123456789012/review/*/report.html")]) && alltrue([for s in jsondecode(aws_iam_role_policy.review_page[0].policy).Statement : s.Sid != "ListReports" || (s.Action == "s3:ListBucket" && s.Resource == "arn:aws:s3:::camosur-data-123456789012" && s.Condition.StringLike["s3:prefix"] == "review/*")]) && alltrue([for s in jsondecode(aws_iam_role_policy.review_page[0].policy).Statement : s.Sid != "ReadStatusKey" || (s.Action == "ssm:GetParameter" && s.Resource == local.status_key_arn)])
    error_message = "The page role reads the status key and review reports and writes answers, nothing else."
  }

  assert {
    condition     = one([for s in jsondecode(aws_iam_role_policy.review_page[0].policy).Statement : s if s.Sid == "WriteAnswers"]).Action == "s3:PutObject" && one([for s in jsondecode(aws_iam_role_policy.review_page[0].policy).Statement : s if s.Sid == "WriteAnswers"]).Resource == "arn:aws:s3:::camosur-data-123456789012/review/answers/*"
    error_message = "The page role may put objects only under review/answers/."
  }

  assert {
    condition     = length([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "review-page" && origin.domain_name == "abcdefghij.lambda-url.us-west-2.on.aws"]) == 1
    error_message = "The distribution has a review-page origin on the function URL host."
  }

  assert {
    condition     = length([for behavior in aws_cloudfront_distribution.this.ordered_cache_behavior : behavior if behavior.path_pattern == "/review/*" && behavior.target_origin_id == "review-page" && toset(behavior.allowed_methods) == toset(["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]) && toset(behavior.cached_methods) == toset(["GET", "HEAD"]) && behavior.cache_policy_id == data.aws_cloudfront_cache_policy.caching_disabled.id]) == 1 && one(one(aws_cloudfront_response_headers_policy.review_page[0].security_headers_config).referrer_policy).referrer_policy == "no-referrer" && one(one(aws_cloudfront_response_headers_policy.review_page[0].security_headers_config).referrer_policy).override
    error_message = "/review/* targets the review-page origin, allows POST for answers, caches nothing."
  }

  assert {
    condition     = one(aws_cloudfront_origin_request_policy.review_page[0].headers_config).header_behavior == "none"
    error_message = "No viewer header is forwarded: CloudFront refuses x-amz-content-sha256 in a policy and uses it to sign without one."
  }

  assert {
    condition     = one(aws_cloudfront_origin_request_policy.review_page[0].query_strings_config).query_string_behavior == "whitelist" && toset(one(one(aws_cloudfront_origin_request_policy.review_page[0].query_strings_config).query_strings).items) == toset(["t"]) && one(aws_cloudfront_origin_request_policy.review_page[0].cookies_config).cookie_behavior == "none"
    error_message = "Only the query string t reaches the page function."
  }
}

run "review_without_a_route_reaches_no_model" {
  command = plan
  variables {
    review_schedule = "rate(1 day)"
    config = {
      networks = { efnet = { servers = ["irc.example.net"] } }
      routes   = { banter = "us.amazon.nova-pro-v1:0" }
    }
  }

  assert {
    condition     = aws_scheduler_schedule.review[0].schedule_expression == "rate(1 day)" && aws_scheduler_schedule.review[0].schedule_expression_timezone == "UTC"
    error_message = "The schedule is passed through, in UTC without config.timezone."
  }

  assert {
    condition     = toset([for s in jsondecode(aws_iam_role_policy.review[0].policy).Statement : s.Sid]) == toset(["OwnLogs", "ReadRequirements", "ListDataBucket", "ReadReplicaAndRuns", "WriteRuns"])
    error_message = "Without a review route the role may not invoke the proxy."
  }
}

run "review_rejects_a_bad_schedule" {
  command = plan
  variables {
    review_schedule = "daily at 4"
  }

  expect_failures = [var.review_schedule]
}
