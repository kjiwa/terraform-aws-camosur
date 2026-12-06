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
  requirements    = "camosur[bedrock]==0.1.0a1\n"
  persona         = "name = \"camosur\"\n"
  alert_email     = "ops@example.com"
  domain_name     = "example.com"
  timezone        = "America/Los_Angeles"
  disclosure      = "auto"
  disclosure_note = "AI character"
  owner_handle    = "op"
  map             = { enabled = false }

  networks = {
    efnet = {
      servers     = [{ host = "irc.example.net" }]
      nicks       = ["relay", "relay_"]
      realname    = "relay"
      ident       = false
      owner_masks = ["*!*op@example.net"]
    }
  }
  routes = {
    banter = {
      model_id            = "us.amazon.nova-pro-v1:0"
      speaks              = true
      max_output_tokens   = 300
      input_usd_per_mtok  = 0.80
      output_usd_per_mtok = 3.20
    }
    guard = {
      model_id            = "us.amazon.nova-lite-v1:0"
      speaks              = false
      max_output_tokens   = 5
      input_usd_per_mtok  = 0.06
      output_usd_per_mtok = 0.24
    }
    reflection = {
      model_id            = "us.amazon.nova-pro-v1:0"
      speaks              = false
      max_output_tokens   = 4000
      input_usd_per_mtok  = 0.80
      output_usd_per_mtok = 3.20
    }
  }
  budget  = { usd_per_day = 1, usd_per_month = 20, soft_ratio = 0.8, lines_per_hour = 30 }
  catchup = { age_half_life_hours = 12, lines_half_life = 14 }
}


run "catchup_rejects_non_positive_half_lives" {
  command = plan
  variables {
    catchup = { age_half_life_hours = 0, lines_half_life = 14 }
  }

  expect_failures = [var.catchup]
}


run "routes_without_guard_are_rejected" {
  command = plan
  variables {
    routes = {
      banter = {
        model_id            = "us.amazon.nova-pro-v1:0"
        speaks              = true
        max_output_tokens   = 300
        input_usd_per_mtok  = 0.80
        output_usd_per_mtok = 3.20
      }
      reflection = {
        model_id            = "us.amazon.nova-pro-v1:0"
        speaks              = false
        max_output_tokens   = 4000
        input_usd_per_mtok  = 0.80
        output_usd_per_mtok = 3.20
      }
    }
  }

  expect_failures = [var.routes]
}


run "slap_rejects_trout_chance_out_of_range" {
  command = plan
  variables {
    slap = { trout_chance = 1.5 }
  }

  expect_failures = [var.slap]
}


run "slap_rejects_negative_cooldown" {
  command = plan
  variables {
    slap = { cooldown_seconds = -1 }
  }

  expect_failures = [var.slap]
}


run "routes_omit_prices_and_reflection_when_disabled" {
  command = plan
  variables {
    reflection = { enabled = false, at = "05:15", lookback_hours = 12, max_events = 500 }
    routes = {
      banter = {
        model_id           = "us.amazon.nova-pro-v1:0"
        speaks             = true
        max_output_tokens  = 300
        max_context_tokens = 4096
      }
      guard = {
        model_id          = "us.amazon.nova-lite-v1:0"
        speaks            = false
        max_output_tokens = 5
      }
    }
  }

  assert {
    condition = (
      !contains(keys(jsondecode(aws_s3_object.brain_config.content).routes.banter), "input_usd_per_mtok") &&
      !contains(keys(jsondecode(aws_s3_object.brain_config.content).routes.banter), "output_usd_per_mtok") &&
      jsondecode(aws_s3_object.brain_config.content).routes.banter.max_context_tokens == 4096 &&
      jsondecode(aws_s3_object.brain_config.content).reflection.enabled == false &&
      jsondecode(aws_s3_object.brain_config.content).reflection.at == "05:15"
    )
    error_message = "Optional route prices are omitted when null, max_context_tokens renders, and reflection route is optional when disabled."
  }
}


run "top_level_defaults_and_server_normalization" {
  command = plan
  variables {
    nicks              = ["topnick"]
    realname           = "topreal"
    owner_masks        = ["*!*op@top.net"]
    default_chattiness = "quiet"
    link_titles        = false
    calendars          = ["us", "intl"]
    networks = {
      efnet = {
        servers = [
          {
            host        = "irc.example.net"
            port        = 6697
            tls         = true
            fingerprint = "AA:BB:CC:DD:EE:FF:00:11:22:33:44:55:66:77:88:99:AA:BB:CC:DD:EE:FF:00:11:22:33:44:55:66:77:88:99"
          }
        ]
        default_chattiness = "chatty"
        link_titles        = true
        calendars          = ["ca"]
      }
    }
  }

  assert {
    condition = (
      jsondecode(aws_s3_object.config.content).networks.efnet.nicks == ["topnick"] &&
      jsondecode(aws_s3_object.config.content).networks.efnet.servers[0].port == 6697 &&
      jsondecode(aws_s3_object.config.content).networks.efnet.servers[0].tls == true &&
      jsondecode(aws_s3_object.config.content).networks.efnet.servers[0].fingerprint == "aabbccddeeff00112233445566778899aabbccddeeff00112233445566778899" &&
      !contains(keys(jsondecode(aws_s3_object.config.content).networks.efnet), "botlist") &&
      jsondecode(aws_s3_object.brain_config.content).default_chattiness == "quiet" &&
      jsondecode(aws_s3_object.brain_config.content).networks.efnet.default_chattiness == "chatty" &&
      jsondecode(aws_s3_object.brain_config.content).link_titles == false &&
      jsondecode(aws_s3_object.brain_config.content).networks.efnet.link_titles == true &&
      jsondecode(aws_s3_object.brain_config.content).calendars == ["US", "INTL"] &&
      jsondecode(aws_s3_object.brain_config.content).networks.efnet.calendars == ["CA"]
    )
    error_message = "Top-level defaults, server port/tls/fingerprint normalization, botlist omission, default_chattiness, link_titles, and calendars render cleanly."
  }
}


run "calendars_rejects_unknown_code" {
  command = plan
  variables {
    calendars = ["JP"]
  }

  expect_failures = [var.calendars]
}


run "weather_proxy_lambda_and_brain_config" {
  command = plan

  assert {
    condition = (
      jsondecode(aws_s3_object.brain_config.content).weather_function == "camosur-weather" &&
      aws_lambda_function.weather.handler == "weather.handler"
    )
    error_message = "Weather proxy Lambda is wired into brain.json."
  }
}
