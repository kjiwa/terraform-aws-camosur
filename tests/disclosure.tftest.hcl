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


run "anthropic_speaking_route_discloses" {
  command = plan
  variables {
    routes = {
      banter = {
        model_id            = "us.anthropic.claude-haiku-4-5-20251001-v1:0"
        speaks              = true
        max_output_tokens   = 300
        input_usd_per_mtok  = 1
        output_usd_per_mtok = 5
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
  }

  assert {
    condition     = jsondecode(aws_s3_object.config.content).networks.efnet.realname == "relay (AI character)"
    error_message = "A speaking anthropic route appends the disclosure note."
  }
}

run "meta_speaking_route_discloses" {
  command = plan
  variables {
    routes = {
      banter = {
        model_id            = "us.meta.llama3-3-70b-instruct-v1:0"
        speaks              = true
        max_output_tokens   = 300
        input_usd_per_mtok  = 1
        output_usd_per_mtok = 1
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
  }

  assert {
    condition     = jsondecode(aws_s3_object.config.content).networks.efnet.realname == "relay (AI character)"
    error_message = "A speaking meta route appends the disclosure note."
  }
}

run "amazon_route_does_not_disclose" {
  command = plan

  assert {
    condition     = jsondecode(aws_s3_object.config.content).networks.efnet.realname == "relay"
    error_message = "An amazon route leaves the realname unchanged."
  }
}

run "on_discloses_for_any_vendor" {
  command = plan
  variables {
    disclosure = "on"
  }

  assert {
    condition     = jsondecode(aws_s3_object.config.content).networks.efnet.realname == "relay (AI character)"
    error_message = "disclosure = on always appends the note."
  }
}

run "silent_anthropic_route_does_not_disclose" {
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
        model_id            = "us.anthropic.claude-haiku-4-5-20251001-v1:0"
        speaks              = false
        max_output_tokens   = 4000
        input_usd_per_mtok  = 1
        output_usd_per_mtok = 5
      }
      guard = {
        model_id            = "us.amazon.nova-lite-v1:0"
        speaks              = false
        max_output_tokens   = 5
        input_usd_per_mtok  = 0.06
        output_usd_per_mtok = 0.24
      }
    }
  }

  assert {
    condition     = jsondecode(aws_s3_object.config.content).networks.efnet.realname == "relay"
    error_message = "A route that does not speak does not trigger disclosure."
  }
}

run "per_network_disclosure_overrides_top_level" {
  command = plan
  variables {
    disclosure = "auto"
    networks = {
      efnet = {
        servers     = [{ host = "irc.example.net" }]
        nicks       = ["relay"]
        realname    = "relay"
        owner_masks = ["*!*op@example.net"]
      }
      tilde = {
        servers         = [{ host = "irc.tilde.chat" }]
        nicks           = ["relay"]
        realname        = "relay"
        disclosure      = "on"
        disclosure_note = "bot"
        owner_masks     = ["*!*op@tilde.chat"]
      }
    }
  }

  assert {
    condition     = jsondecode(aws_s3_object.config.content).networks.efnet.realname == "relay" && jsondecode(aws_s3_object.config.content).networks.tilde.realname == "relay (bot)"
    error_message = "A network can enable disclosure and set its own note without affecting other networks."
  }
}
