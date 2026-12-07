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

override_resource {
  target          = aws_cloudwatch_log_group.relay
  override_during = plan
  values          = { name = "/camosur/relay" }
}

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

# files/tests/camosur.json is what examples/minimal renders; the pytest feeds it
# to `camosur check`.
run "the_example_config_renders_the_fixture" {
  command = plan
  variables {
    config = {
      timezone = "UTC"
      owner    = { handle = "alice" }
      networks = {
        irc = {
          servers     = [{ host = "irc.example.org" }]
          nicks       = ["camosur", "camosur_"]
          owner_masks = ["alice!*@example.com"]
        }
      }
      routes = {
        banter     = "global.anthropic.claude-haiku-4-5-20251001-v1:0"
        guard      = "us.amazon.nova-lite-v1:0"
        reflection = "us.amazon.nova-pro-v1:0"
      }
      budget = {
        usd_per_day   = 0.50
        usd_per_month = 5.00
      }
    }
  }

  assert {
    condition     = jsondecode(aws_s3_object.config.content) == jsondecode(file("${path.module}/files/tests/camosur.json"))
    error_message = "camosur.json is the caller's config plus out, family, pages and aws."
  }

  assert {
    condition     = length(setsubtract(setsubtract(keys(jsondecode(aws_s3_object.config.content)), keys(var.config)), local.module_keys)) == 0
    error_message = "Every key the module adds is one config may not set."
  }

  assert {
    condition     = aws_s3_object.config.key == "config/camosur.json" && aws_lambda_function.weather.handler == "weather.handler"
    error_message = "The config is uploaded as config/camosur.json."
  }
}

run "spend_alarms_follow_the_budget" {
  command = plan
  variables {
    config = {
      networks = { irc = { servers = ["irc.example.org"] } }
      routes   = { banter = "us.amazon.nova-pro-v1:0" }
      budget   = { usd_per_day = 4, soft_ratio = 0.5 }
    }
  }

  assert {
    condition     = aws_cloudwatch_metric_alarm.spend_soft.threshold == 2 && aws_cloudwatch_metric_alarm.spend_hard.threshold == 4
    error_message = "The soft alarm is usd_per_day * soft_ratio and the hard one usd_per_day."
  }
}

run "spend_alarms_default_without_a_budget" {
  command = plan

  assert {
    condition     = aws_cloudwatch_metric_alarm.spend_soft.threshold == 0.8 && aws_cloudwatch_metric_alarm.spend_hard.threshold == 1
    error_message = "Without a budget the alarms follow camosur's defaults."
  }
}

run "config_must_be_an_object" {
  command = plan
  variables {
    config = "networks"
  }

  expect_failures = [var.config]
}

run "config_may_not_set_where_it_publishes" {
  command = plan
  variables {
    config = {
      out      = "s3://elsewhere"
      networks = { irc = { servers = ["irc.example.org"] } }
      routes   = { banter = "us.amazon.nova-pro-v1:0" }
    }
  }

  expect_failures = [var.config]
}

run "config_may_not_set_pages" {
  command = plan
  variables {
    config = {
      pages    = { url = "https://elsewhere.example" }
      networks = { irc = { servers = ["irc.example.org"] } }
      routes   = { banter = "us.amazon.nova-pro-v1:0" }
    }
  }

  expect_failures = [var.config]
}

run "a_network_may_not_set_its_family" {
  command = plan
  variables {
    config = {
      networks = { irc = { servers = ["irc.example.org"], family = "inet" } }
      routes   = { banter = "us.amazon.nova-pro-v1:0" }
    }
  }

  expect_failures = [var.config]
}

run "config_needs_a_network" {
  command = plan
  variables {
    config = {
      networks = {}
      routes   = { banter = "us.amazon.nova-pro-v1:0" }
    }
  }

  expect_failures = [var.config]
}

run "config_needs_a_banter_route" {
  command = plan
  variables {
    config = {
      networks = { irc = { servers = ["irc.example.org"] } }
      routes   = { guard = "us.amazon.nova-lite-v1:0" }
    }
  }

  expect_failures = [var.config]
}

run "a_route_outside_bedrock_is_rejected" {
  command = plan
  variables {
    config = {
      networks = { irc = { servers = ["irc.example.org"] } }
      routes = {
        banter = "us.amazon.nova-pro-v1:0"
        guard  = { model = "ollama:llama3.2:3b" }
      }
    }
  }

  expect_failures = [var.config]
}

# The review Lambda's TZ is ":UTC", which camosur rejects as a detected zone.
run "a_config_without_a_timezone_is_rendered_in_utc" {
  command = plan

  variables {
    config = {
      networks = { irc = { servers = ["irc.example.org"] } }
      routes   = { banter = "us.amazon.nova-pro-v1:0" }
    }
  }

  assert {
    condition     = try(jsondecode(aws_s3_object.config.content).timezone, "") == "UTC"
    error_message = "camosur.json always names a timezone."
  }
}

run "a_configured_timezone_is_kept" {
  command = plan

  assert {
    condition     = jsondecode(aws_s3_object.config.content).timezone == "America/Los_Angeles"
    error_message = "The caller's timezone wins."
  }
}
