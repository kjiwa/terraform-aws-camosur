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

mock_provider "dns" {
  mock_data "dns_aaaa_record_set" {
    defaults = { addrs = ["2001:db8::1"] }
  }
  mock_data "dns_a_record_set" {
    defaults = { addrs = ["192.0.2.1"] }
  }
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

# Computed at apply; the routes embed them.
override_resource {
  target          = aws_internet_gateway.this
  override_during = plan
  values          = { id = "igw-0123456789abcdef0" }
}

override_resource {
  target          = aws_egress_only_internet_gateway.this
  override_during = plan
  values          = { id = "eigw-0123456789abcdef0" }
}

# Computed at apply; the IAM policy and the A record embed them.
override_resource {
  target          = aws_eip.this
  override_during = plan
  values          = { id = "eipalloc-0123456789abcdef0", public_ip = "192.0.2.10" }
}

# Computed at apply; the IAM policies embed them.
override_resource {
  target          = aws_cloudwatch_log_group.relay
  override_during = plan
  values          = { arn = "arn:aws:logs:us-west-2:123456789012:log-group:/camosur/relay" }
}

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
    id                          = "camosur-data-123456789012"
    arn                         = "arn:aws:s3:::camosur-data-123456789012"
    bucket_regional_domain_name = "camosur-data-123456789012.s3.us-west-2.amazonaws.com"
  }
}

override_resource {
  target          = aws_cloudfront_distribution.this
  override_during = plan
  values          = { arn = "arn:aws:cloudfront::123456789012:distribution/EXAMPLE" }
}

override_resource {
  target          = aws_cloudfront_origin_access_control.map
  override_during = plan
  values          = { id = "E1MAPOAC12345" }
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

run "egress_is_ipv6_or_s3_on_known_ports" {
  command = plan

  assert {
    condition = alltrue([
      for rule in [
        aws_vpc_security_group_egress_rule.relay_s3,
        aws_vpc_security_group_egress_rule.relay_https_ipv6,
        aws_vpc_security_group_egress_rule.relay_irc_ipv6,
      ] :
      rule.cidr_ipv4 == null && contains([443, 6697], rule.from_port) && rule.from_port == rule.to_port && (rule.cidr_ipv6 == "::/0" || rule.prefix_list_id == data.aws_ec2_managed_prefix_list.s3.id)
    ])
    error_message = "Relay egress is ::/0 or the S3 prefix list on 443 or 6697, never IPv4."
  }

  assert {
    condition     = aws_vpc_security_group_egress_rule.relay_s3.from_port == 443 && aws_vpc_security_group_egress_rule.relay_irc_ipv6.from_port == 6697
    error_message = "The S3 rule is 443 and the IRC rule is 6697."
  }

  assert {
    condition     = aws_vpc_security_group_ingress_rule.relay_ssh_from_eice.from_port == 22 && aws_vpc_security_group_ingress_rule.relay_ssh_from_eice.to_port == 22 && aws_vpc_security_group_ingress_rule.relay_ssh_from_eice.referenced_security_group_id == aws_security_group.eice.id
    error_message = "With ident off the only ingress is SSH from the EICE security group."
  }
}

run "reverse_dns_off_has_no_ipv4_path" {
  command = plan

  assert {
    condition     = length(aws_eip.this) == 0 && length(aws_eip_domain_name.this) == 0 && length(aws_internet_gateway.this) == 0 && length(aws_route.ipv4_egress) == 0 && length(aws_route53_record.eip_a) == 0
    error_message = "With reverse_dns off there is no Elastic IP, PTR, internet gateway, IPv4 route or A record."
  }

  assert {
    condition     = length(aws_vpc_security_group_egress_rule.relay_irc_ipv4) == 0
    error_message = "With reverse_dns off there is no IPv4 egress rule."
  }

  assert {
    condition     = jsondecode(aws_s3_object.config.content).family == "inet6"
    error_message = "With reverse_dns off the relay connects over IPv6."
  }

  assert {
    condition     = strcontains(local.user_data, "readonly EIP_ALLOC=\"\"\n")
    error_message = "With reverse_dns off the boot script gets an empty allocation id."
  }

  assert {
    condition     = alltrue([for statement in jsondecode(aws_iam_role_policy.instance.policy).Statement : statement.Sid != "ClaimElasticIp"])
    error_message = "With reverse_dns off the instance role cannot associate addresses."
  }
}

run "reverse_dns_on_builds_the_ipv4_path" {
  command = plan
  variables {
    reverse_dns = true
  }

  assert {
    condition     = length(aws_eip.this) == 1 && aws_eip.this[0].domain == "vpc" && length(aws_internet_gateway.this) == 1
    error_message = "With reverse_dns on there is one Elastic IP in the VPC domain and an internet gateway."
  }

  assert {
    condition     = aws_eip_domain_name.this[0].domain_name == "camosur.example.com" && aws_eip_domain_name.this[0].allocation_id == "eipalloc-0123456789abcdef0"
    error_message = "The PTR is camosur.<domain> on the allocation."
  }

  assert {
    condition     = aws_route53_record.eip_a[0].name == "camosur.example.com" && aws_route53_record.eip_a[0].type == "A" && aws_route53_record.eip_a[0].ttl == 300
    error_message = "The forward record is an A record for camosur.<domain> with a 300 second TTL."
  }

  assert {
    condition     = contains(aws_route53_record.eip_a[0].records, aws_eip.this[0].public_ip)
    error_message = "The forward record points at the Elastic IP."
  }

  assert {
    condition     = aws_route.ipv4_egress[0].destination_cidr_block == "0.0.0.0/0"
    error_message = "The default IPv4 route is 0.0.0.0/0."
  }

  assert {
    condition     = aws_vpc_security_group_egress_rule.relay_irc_ipv4[0].cidr_ipv4 == "0.0.0.0/0" && aws_vpc_security_group_egress_rule.relay_irc_ipv4[0].from_port == 6697 && aws_vpc_security_group_egress_rule.relay_irc_ipv4[0].to_port == 6697 && aws_vpc_security_group_egress_rule.relay_irc_ipv4[0].ip_protocol == "tcp"
    error_message = "The only IPv4 egress is IRC over TLS on 6697."
  }

  assert {
    condition     = jsondecode(aws_s3_object.config.content).family == "inet"
    error_message = "With reverse_dns on the relay connects over IPv4."
  }

  assert {
    condition     = strcontains(local.user_data, "readonly EIP_ALLOC=\"eipalloc-0123456789abcdef0\"\n")
    error_message = "With reverse_dns on the boot script gets the allocation id."
  }

  assert {
    condition = one([
      for statement in jsondecode(aws_iam_role_policy.instance.policy).Statement : statement if statement.Sid == "ClaimElasticIp"
      ]) == {
      Sid    = "ClaimElasticIp"
      Effect = "Allow"
      Action = "ec2:AssociateAddress"
      Resource = [
        "arn:aws:ec2:us-west-2:123456789012:elastic-ip/eipalloc-0123456789abcdef0",
        "arn:aws:ec2:us-west-2:123456789012:instance/*",
        "arn:aws:ec2:us-west-2:123456789012:network-interface/*",
      ]
    }
    error_message = "The instance role may associate only the allocation, with instances and interfaces in this account and region."
  }

  assert {
    condition = alltrue([
      for rule in [
        aws_vpc_security_group_egress_rule.relay_s3,
        aws_vpc_security_group_egress_rule.relay_https_ipv6,
        aws_vpc_security_group_egress_rule.relay_irc_ipv6,
        aws_vpc_security_group_egress_rule.relay_irc_ipv4[0],
      ] :
      contains([443, 6697], rule.from_port) && rule.from_port == rule.to_port
    ])
    error_message = "Relay egress stays on 443 and 6697."
  }
}

run "ident_off_opens_nothing" {
  command = plan

  assert {
    condition     = length(aws_internet_gateway.this) == 0 && length(aws_vpc_security_group_ingress_rule.relay_ident_ipv6) == 0 && length(aws_vpc_security_group_ingress_rule.relay_ident_ipv4) == 0
    error_message = "With ident off there is no internet gateway and no tcp/113 rule."
  }

  assert {
    condition     = !strcontains(base64decode(regex("readonly RELAY_UNIT=\"([^\"]+)\"", local.user_data)[0]), "CAP_NET_BIND_SERVICE")
    error_message = "With ident off the unit holds no capability."
  }
}

run "ident_on_allowlists_each_server_address" {
  command = plan
  variables {
    config = {
      networks = {
        efnet = {
          servers     = [{ host = "irc.example.net" }]
          nicks       = ["relay"]
          ident       = true
          owner_masks = ["*!*op@example.net"]
        }
      }
      routes = { banter = "us.amazon.nova-pro-v1:0" }
    }
  }

  assert {
    condition     = length(aws_internet_gateway.this) == 1 && length(aws_route.ipv4_egress) == 0
    error_message = "With ident on there is an internet gateway and still no IPv4 default route."
  }

  assert {
    condition     = aws_route.ipv6_egress.destination_ipv6_cidr_block == "::/0" && aws_route.ipv6_egress.gateway_id == aws_internet_gateway.this[0].id && aws_route.ipv6_egress.egress_only_gateway_id == null
    error_message = "With ident on the IPv6 default route uses the internet gateway: AWS refuses a second IPv6 route through it beside an egress-only one."
  }

  assert {
    condition = length(aws_vpc_security_group_ingress_rule.relay_ident_ipv6) == 1 && alltrue([
      for rule in aws_vpc_security_group_ingress_rule.relay_ident_ipv6 :
      rule.cidr_ipv6 == "2001:db8::1/128" && rule.from_port == 113 && rule.to_port == 113 && rule.ip_protocol == "tcp" && rule.cidr_ipv4 == null
    ])
    error_message = "Each server address gets one tcp/113 rule from its /128."
  }

  assert {
    condition     = length(aws_vpc_security_group_ingress_rule.relay_ident_ipv4) == 0
    error_message = "Without reverse_dns there are no IPv4 ident rules."
  }

  assert {
    condition     = strcontains(base64decode(regex("readonly RELAY_UNIT=\"([^\"]+)\"", local.user_data)[0]), "AmbientCapabilities=CAP_NET_BIND_SERVICE\nCapabilityBoundingSet=CAP_NET_BIND_SERVICE\n")
    error_message = "With ident on the unit may bind tcp/113."
  }

  assert {
    condition     = strcontains(local.user_data, "chown root:relay /etc/relay/env\n  chmod 0640 /etc/relay/env\n")
    error_message = "/etc/relay/env must be restricted to root:relay 0640."
  }

  assert {
    condition     = strcontains(base64decode(regex("readonly RELAY_UNIT=\"([^\"]+)\"", local.user_data)[0]), "PrivateDevices=true\nProtectKernelTunables=true\nProtectKernelModules=true\nProtectKernelLogs=true\nProtectControlGroups=true\nLockPersonality=true\n")
    error_message = "Systemd unit must include kernel/device hardening directives."
  }
}

run "ident_with_reverse_dns_allowlists_ipv4_servers" {
  command = plan
  variables {
    reverse_dns = true
    config = {
      networks = {
        efnet = {
          servers     = ["irc.example.net:6697"]
          nicks       = ["relay"]
          ident       = true
          owner_masks = ["*!*op@example.net"]
        }
      }
      routes = { banter = "us.amazon.nova-pro-v1:0" }
    }
  }

  assert {
    condition     = keys(data.dns_a_record_set.ident) == ["irc.example.net"]
    error_message = "A host:port server string is resolved by its host."
  }

  assert {
    condition = length(aws_vpc_security_group_ingress_rule.relay_ident_ipv4) == 1 && alltrue([
      for rule in aws_vpc_security_group_ingress_rule.relay_ident_ipv4 :
      rule.cidr_ipv4 == "192.0.2.1/32" && rule.from_port == 113 && rule.to_port == 113 && rule.ip_protocol == "tcp" && rule.cidr_ipv6 == null
    ])
    error_message = "With reverse_dns each server's IPv4 address gets one tcp/113 rule from its /32."
  }

  assert {
    condition     = length(aws_internet_gateway.this) == 1 && length(aws_vpc_security_group_ingress_rule.relay_ident_ipv6) == 0 && aws_route.ipv6_egress.egress_only_gateway_id == aws_egress_only_internet_gateway.this.id
    error_message = "With reverse_dns the relay connects over IPv4, so there are no IPv6 rules or routes, and the internet gateway is shared."
  }
}

run "iam_statements_stay_scoped" {
  command = plan

  assert {
    condition = alltrue([
      for statement in jsondecode(aws_iam_role_policy.instance.policy).Statement :
      statement.Action == "cloudwatch:PutMetricData" ? (
        statement.Resource == "*" && statement.Condition.StringEquals["cloudwatch:namespace"] == "camosur"
        ) : alltrue([
          for resource in tolist(flatten([statement.Resource])) :
          contains([
            aws_lambda_function.this.arn,
            aws_lambda_function.weather.arn,
            aws_s3_bucket.this.arn,
            aws_s3_bucket.data.arn,
            "${aws_s3_bucket.data.arn}/*",
            "${aws_cloudwatch_log_group.relay.arn}:*",
            "${aws_s3_bucket.this.arn}/relay/*",
            "${aws_s3_bucket.this.arn}/config/*",
            "arn:aws:ssm:us-west-2:123456789012:parameter/camosur/status-key",
            "arn:aws:autoscaling:us-west-2:123456789012:autoScalingGroup:*:autoScalingGroupName/${aws_autoscaling_group.this.name}",
          ], resource)
      ])
    ])
    error_message = "Every statement targets the proxy function, the two buckets (the relay bucket only at relay/ and config/), the log group, the status key or the group; only PutMetricData is on * and it is namespace-conditioned."
  }
}

run "instance_contract" {
  command = plan

  assert {
    condition     = one(aws_launch_template.this["x86_64"].metadata_options).http_tokens == "required" && one(aws_launch_template.this["x86_64"].metadata_options).http_put_response_hop_limit == 1
    error_message = "IMDSv2 is required with a hop limit of 1."
  }

  assert {
    condition     = length(aws_launch_template.this["x86_64"].network_interfaces) == 0 && aws_launch_template.this["x86_64"].key_name == null
    error_message = "No public address request and no static key."
  }

  assert {
    condition     = toset([for override in one(aws_autoscaling_group.this.mixed_instances_policy).launch_template[0].override : override.instance_type]) == toset(["t3a.micro", "t3.micro", "t4g.micro"])
    error_message = "Only burstable micro types are allowed."
  }

  assert {
    condition     = aws_autoscaling_group.this.min_size == 1 && aws_autoscaling_group.this.desired_capacity == 1 && aws_autoscaling_group.this.max_size == 1 && !aws_autoscaling_group.this.capacity_rebalance
    error_message = "One instance at most and no capacity rebalancing: two instances would be two Litestream writers."
  }

  assert {
    condition     = one(aws_autoscaling_group.this.instance_refresh).preferences[0].min_healthy_percentage == 0 && one(aws_autoscaling_group.this.instance_refresh).preferences[0].max_healthy_percentage == 100
    error_message = "A refresh replaces the instance in place: the old one stops before the new one starts."
  }

  assert {
    condition     = aws_autoscaling_lifecycle_hook.launching.default_result == "ABANDON" && aws_autoscaling_lifecycle_hook.launching.name == local.lifecycle_hook_name
    error_message = "A launch waits for the relay to be ready, and an expired wait abandons the instance."
  }
}

run "relay_logs_are_shipped_to_a_log_group" {
  command = plan

  assert {
    condition     = aws_cloudwatch_log_group.relay.name == "/camosur/relay" && aws_cloudwatch_log_group.relay.retention_in_days == 30
    error_message = "Relay logs go to /camosur/relay for 30 days."
  }

  assert {
    condition     = jsondecode(aws_s3_object.config.content).aws.log_group == aws_cloudwatch_log_group.relay.name
    error_message = "camosur.json names the log group."
  }

  assert {
    condition = one([
      for statement in jsondecode(aws_iam_role_policy.instance.policy).Statement : statement if statement.Sid == "ShipRelayLogs"
      ]) == {
      Sid      = "ShipRelayLogs"
      Effect   = "Allow"
      Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
      Resource = "arn:aws:logs:us-west-2:123456789012:log-group:/camosur/relay:*"
    }
    error_message = "The instance role writes streams in the relay log group only."
  }

  assert {
    condition     = alltrue([for query in [aws_cloudwatch_query_definition.relay_errors, aws_cloudwatch_query_definition.relay_ctcp] : contains(query.log_group_names, aws_cloudwatch_log_group.relay.name)])
    error_message = "Both saved queries read the relay log group."
  }
}

run "units_run_the_runner_on_the_state_directory_database" {
  command = plan

  assert {
    condition     = strcontains(local.relay_unit, "ExecStart=/opt/relay/current/venv/bin/camosur run --only relay --config /opt/relay/current/camosur.json --db /var/lib/camosur/camosur.db\n")
    error_message = "The relay unit runs `camosur run --only relay` on /var/lib/camosur/camosur.db."
  }

  assert {
    condition     = strcontains(local.brain_unit, "ExecStart=/opt/relay/current/venv/bin/camosur run --only brain --config /opt/relay/current/camosur.json --db /var/lib/camosur/camosur.db\n")
    error_message = "The brain unit runs `camosur run --only brain` on the same database."
  }

  assert {
    condition = alltrue([
      for unit in [local.relay_unit, local.brain_unit, local.restore_unit, local.litestream_unit] :
      strcontains(unit, "StateDirectory=camosur\n") && strcontains(unit, "User=relay\n")
    ])
    error_message = "Every unit runs as relay and owns /var/lib/camosur through StateDirectory."
  }
}

run "units_start_after_the_restore_and_stop_before_litestream" {
  command = plan

  assert {
    condition = alltrue([
      for unit in [local.relay_unit, local.brain_unit] :
      strcontains(unit, "Requires=camosur-restore.service\n") && strcontains(unit, "After=network-online.target camosur-restore.service litestream.service\n")
    ])
    error_message = "The relay and the brain require the restore and start after it and after Litestream, so they stop before it."
  }

  assert {
    condition     = strcontains(local.litestream_unit, "Requires=camosur-restore.service\n") && strcontains(local.litestream_unit, "After=network-online.target camosur-restore.service\n") && !strcontains(local.litestream_unit, "litestream.service")
    error_message = "Litestream requires the restore and starts after it, and orders after nothing else of ours."
  }

  assert {
    condition     = strcontains(local.restore_unit, "Type=oneshot\nRemainAfterExit=yes\n") && strcontains(local.restore_unit, "litestream restore -config /etc/litestream.yml -if-db-not-exists -if-replica-exists /var/lib/camosur/camosur.db\n")
    error_message = "The restore is a oneshot that stays active, and restores only a missing database from an existing replica."
  }
}

run "litestream_replicates_the_database_the_units_open" {
  command = plan

  assert {
    condition     = regex("path: (\\S+)", local.litestream_config)[0] == local.database_path && alltrue([for unit in [local.relay_unit, local.brain_unit, local.restore_unit] : strcontains(unit, " ${local.database_path}")])
    error_message = "Litestream replicates the path every unit opens."
  }

  assert {
    condition     = strcontains(local.litestream_config, "      url: s3://camosur-data-123456789012/camosur.db\n") && strcontains(local.litestream_config, "      region: us-west-2\n") && strcontains(local.litestream_config, "      sync-interval: 10s\n") && strcontains(local.litestream_config, "    replica:\n")
    error_message = "The replica is the data bucket's camosur.db in the region, synced every 10 seconds."
  }

  assert {
    condition     = strcontains("\n${local.litestream_config}", "\nl0-retention-check-interval: 1h\n")
    error_message = "The L0 retention check runs hourly."
  }

  assert {
    condition     = strcontains(local.litestream_unit, "litestream replicate -config /etc/litestream.yml\n")
    error_message = "The unit replicates from /etc/litestream.yml."
  }
}

run "boot_installs_every_unit_and_waits_for_all_three" {
  command = plan

  assert {
    condition = alltrue([
      for name in ["RELAY_UNIT", "BRAIN_UNIT", "RESTORE_UNIT", "LITESTREAM_UNIT", "LITESTREAM_CONFIG", "SECRETS_SCRIPT", "JOURNAL_SCRIPT", "JOURNAL_UNIT", "JOURNAL_TIMER"] :
      length(regexall("readonly ${name}=\"[A-Za-z0-9+/=]+\"\n", local.user_data)) == 1
    ])
    error_message = "The boot script receives the rendered files and the two scripts."
  }

  assert {
    condition     = strcontains(local.user_data, "systemctl enable --now litestream.service relay.service brain.service relay-sync.timer")
    error_message = "Boot enables the three services together; the restore runs first by its ordering."
  }

  assert {
    condition     = base64decode(regex("readonly RELAY_ENV=\"([^\"]+)\"", local.user_data)[0]) == "AWS_DEFAULT_REGION=us-west-2\nAWS_USE_DUALSTACK_ENDPOINT=true\nRELAY_BUCKET=camosur-relay-123456789012\nMETRIC_NAMESPACE=camosur\nRELAY_LOG_GROUP=${aws_cloudwatch_log_group.relay.name}\n"
    error_message = "/etc/relay/env names the region, the dual-stack endpoints, the relay bucket, the metric namespace and the log group, and no SASL parameter without a SASL network."
  }

  assert {
    condition     = alltrue([for template in aws_launch_template.this : length(template.user_data) * 3 / 4 <= 16384])
    error_message = "User data stays within the EC2 limit of 16384 bytes."
  }

  assert {
    condition     = alltrue([for template in aws_launch_template.this : template.user_data == base64gzip(local.user_data)])
    error_message = "User data is gzipped, which cloud-init unpacks."
  }
}

run "journals_are_shipped_from_boot_on" {
  command = plan

  assert {
    condition     = strcontains(local.user_data, "  write_files\n  trap ship_failed_boot EXIT\n  systemctl enable --now journal-ship.timer\n  install_python\n")
    error_message = "The shipper is installed and enabled before the first step that can fail, and a failed boot ships once more."
  }

  assert {
    condition     = strcontains(file("${path.module}/files/journal-ship.sh"), "--log-group-name \"$RELAY_LOG_GROUP\"") && strcontains(file("${path.module}/files/journal-ship.service"), "EnvironmentFile=/etc/relay/env\n")
    error_message = "journal-ship writes to the group /etc/relay/env names."
  }

  assert {
    condition     = strcontains(aws_cloudwatch_metric_alarm.release_rejected.alarm_description, "the relay-sync stream in ${aws_cloudwatch_log_group.relay.name}")
    error_message = "The rejected-release alarm points at the shipped stream."
  }
}

run "no_sasl_network_reads_no_password" {
  command = plan

  assert {
    condition     = strcontains(local.relay_unit, "ExecStart=/opt/relay/current/venv/bin/camosur run --only relay ")
    error_message = "Without SASL the relay starts camosur directly."
  }

  assert {
    condition     = !strcontains(aws_iam_role_policy.instance.policy, "ReadSaslPasswords")
    error_message = "Without SASL the instance may read no password."
  }
}

run "a_sasl_network_reads_its_password_from_parameter_store" {
  command = plan
  variables {
    config = {
      networks = {
        efnet = {
          servers       = [{ host = "irc.example.net" }]
          nicks         = ["relay"]
          owner_masks   = ["*!*op@example.net"]
          sasl_username = null
        }
        libera-test = {
          servers        = [{ host = "irc.example.org" }]
          nicks          = ["relay"]
          sasl_username  = "relay"
          owner_accounts = ["ada"]
        }
        named = {
          servers           = [{ host = "irc.example.com" }]
          nicks             = ["relay"]
          sasl_username     = "relay"
          sasl_password_env = "NAMED_PASSWORD" # gitleaks:allow (a variable name)
          owner_accounts    = ["ada"]
        }
        shared = {
          servers           = [{ host = "irc.example.io" }]
          nicks             = ["relay"]
          sasl_username     = "relay"
          sasl_password_env = "NAMED_PASSWORD" # gitleaks:allow (a variable name)
          owner_accounts    = ["ada"]
        }
      }
      routes = { banter = "us.amazon.nova-pro-v1:0" }
    }
  }

  assert {
    condition     = strcontains(local.relay_env, "RELAY_SASL_PARAMETERS=\"CAMOSUR_SASL_PASSWORD_LIBERA_TEST=/camosur/sasl/libera-test NAMED_PASSWORD=/camosur/sasl/named NAMED_PASSWORD=/camosur/sasl/shared\"\n")
    error_message = "Each SASL network pairs the variable camosur reads with its parameter; a network without SASL, or with a null username, has none."
  }

  assert {
    condition     = strcontains(local.relay_unit, "ExecStart=/usr/local/bin/relay-secrets /opt/relay/current/venv/bin/camosur run --only relay ") && strcontains(local.brain_unit, "ExecStart=/opt/relay/current/venv/bin/camosur run --only brain ")
    error_message = "Only the relay runs through relay-secrets."
  }

  assert {
    condition = one([
      for statement in jsondecode(aws_iam_role_policy.instance.policy).Statement : statement
      if statement.Sid == "ReadSaslPasswords"
      ]) == {
      Sid      = "ReadSaslPasswords"
      Effect   = "Allow"
      Action   = "ssm:GetParameter"
      Resource = ["arn:aws:ssm:us-west-2:123456789012:parameter/camosur/sasl/libera-test", "arn:aws:ssm:us-west-2:123456789012:parameter/camosur/sasl/named", "arn:aws:ssm:us-west-2:123456789012:parameter/camosur/sasl/shared"]
    }
    error_message = "The instance may read exactly the SASL parameters."
  }
}

run "converse_policy_bedrock_is_exactly_the_route_models" {
  command = plan
  variables {
    config = {
      networks = { efnet = { servers = ["irc.example.net"] } }
      routes = {
        banter       = "us.amazon.nova-pro-v1:0"
        west_marches = "bedrock:us.amazon.nova-pro-v1:0"
        guard        = { model = "us.amazon.nova-lite-v1:0", max_context_tokens = 4096 }
        review       = { model = "amazon.nova-micro-v1:0" }
      }
    }
  }

  assert {
    condition = toset(flatten([
      for statement in jsondecode(aws_iam_role_policy.converse.policy).Statement :
      tolist(flatten([statement.Resource])) if startswith(statement.Sid, "Bedrock")
      ])) == toset([
      "arn:aws:bedrock:us-west-2:123456789012:inference-profile/us.amazon.nova-pro-v1:0",
      "arn:aws:bedrock:us-west-2:123456789012:inference-profile/us.amazon.nova-lite-v1:0",
      "arn:aws:bedrock:*::foundation-model/amazon.nova-pro-v1:0",
      "arn:aws:bedrock:*::foundation-model/amazon.nova-lite-v1:0",
      "arn:aws:bedrock:us-west-2::foundation-model/amazon.nova-micro-v1:0",
    ])
    error_message = "Bedrock resources are the route profiles and their foundation models, and a direct model, nothing else."
  }

  assert {
    condition = alltrue([
      for statement in jsondecode(aws_iam_role_policy.converse.policy).Statement :
      statement.Sid == "BedrockInvokeProfiledModel" ? length(statement.Condition.StringEquals["bedrock:InferenceProfileArn"]) == 2 : true
    ])
    error_message = "Foundation-model access is conditioned on the route profiles."
  }
}

run "zips_carry_their_packages_and_the_shared_kernel" {
  command = plan

  assert {
    condition     = [for source in data.archive_file.converse.source : source.filename] == ["bedrock_proxy.py"] && one([for source in data.archive_file.converse.source : source.content]) == file("${path.module}/files/converse.py")
    error_message = "The proxy zip carries files/converse.py as bedrock_proxy.py at its root and nothing else."
  }

  assert {
    condition     = aws_lambda_function.this.handler == "bedrock_proxy.handler" && aws_lambda_function.this.function_name == "camosur-converse" && toset(aws_lambda_function.this.architectures) == toset(["arm64"]) && aws_lambda_function.this.memory_size == 128 && aws_lambda_function.this.timeout == 120
    error_message = "The proxy is camosur-converse: handler bedrock_proxy.handler, arm64, 128 MB, 120 seconds."
  }

  assert {
    condition     = aws_s3_object.requirements.key == "relay/requirements.txt" && aws_s3_object.requirements.content == var.requirements
    error_message = "The requirements lock is uploaded to relay/requirements.txt."
  }

  assert {
    condition     = aws_s3_object.persona.key == "config/persona.toml" && aws_s3_object.persona.content == var.persona
    error_message = "The persona config is uploaded to config/persona.toml."
  }

  assert {
    condition = alltrue([
      for key in [aws_s3_object.config.key, aws_s3_object.persona.key, aws_s3_object.requirements.key] :
      strcontains(file("${path.module}/files/relay-sync.sh"), "fetch ${key} ")
    ])
    error_message = "relay-sync.sh fetches every object the module uploads."
  }
}

run "status_page_is_wired_to_the_brain_and_the_edge" {
  command = plan

  assert {
    condition     = jsondecode(aws_s3_object.config.content).pages == { url = "https://example.com", key = "ssm:/camosur/status-key" } && jsondecode(aws_s3_object.config.content).out == "s3://camosur-data-123456789012"
    error_message = "camosur.json links the pages from the apex, signs them with the status key and publishes to the data bucket."
  }

  assert {
    condition = alltrue([
      for statement in jsondecode(aws_iam_role_policy.instance.policy).Statement :
      statement.Resource == "arn:aws:ssm:us-west-2:123456789012:parameter/camosur/status-key" if statement.Sid == "ReadStatusKey"
    ]) && length([for statement in jsondecode(aws_iam_role_policy.instance.policy).Statement : 1 if statement.Sid == "ReadStatusKey"]) == 1
    error_message = "The instance reads only the status key parameter, without kms:Decrypt: the parameter uses the default key."
  }

  assert {
    condition     = local.status_plugin_environment == { STATUS_KEY_PARAMETER = "/camosur/status-key", STATUS_BUCKET = "camosur-data-123456789012", STATUS_OBJECT = "status/sections.json" }
    error_message = "The plugin reads the published object and the key parameter, and needs no table, timezone or budget."
  }

  assert {
    condition = local.status_plugin_policy.Statement[1] == {
      Sid      = "ReadSections"
      Effect   = "Allow"
      Action   = "s3:GetObject"
      Resource = "arn:aws:s3:::camosur-data-123456789012/status/sections.json"
    } && length(local.status_plugin_policy.Statement) == 2
    error_message = "The plugin reads the signing key and the status object, nothing else."
  }

  assert {
    condition     = aws_acm_certificate.this.domain_name == var.domain_name && aws_cloudfront_distribution.this.aliases == toset([var.domain_name])
    error_message = "The certificate and the distribution serve the apex."
  }

  assert {
    condition     = strcontains(jsondecode(regex("var SIGNIN_CSP = (\".*\");\n", aws_cloudfront_function.edge.code)[0]), "script-src 'sha256-${base64sha256(regex("<script>((?s:.*?))</script>", jsondecode(regex("var SIGNIN_HTML = (\".*\");\n", aws_cloudfront_function.edge.code)[0]))[0])}'")
    error_message = "The sign-in CSP carries the hash of the script the page serves."
  }

  assert {
    condition     = length(regexall("localStorage[.]setItem[(]['\"]${local.status_token_key}['\"]", jsondecode(regex("var SIGNIN_HTML = (\".*\");\n", aws_cloudfront_function.edge.code)[0]))) == 1
    error_message = "The sign-in page stores the token under the key the status page reads."
  }

  assert {
    condition     = !strcontains(file("${path.module}/files/signin.js"), local.status_token_key)
    error_message = "signin.js takes the token key from local.status_token_key, not a copy of it."
  }
}

run "instance_reaches_the_proxy_and_the_data_bucket" {
  command = plan

  assert {
    condition = toset([for statement in jsondecode(aws_iam_role_policy.instance.policy).Statement : statement.Sid]) == toset([
      "InvokeConverse", "InvokeWeather", "ReadStatusKey", "ReplicateDatabase", "ReadRelayBucket", "ListRelayBucket", "CompleteLaunchHook", "ShipRelayLogs", "PublishSiteUp",
    ])
    error_message = "The instance allowlist is exactly these statements."
  }

  assert {
    condition = one([
      for statement in jsondecode(aws_iam_role_policy.instance.policy).Statement : statement if statement.Sid == "InvokeConverse"
      ]) == {
      Sid      = "InvokeConverse"
      Effect   = "Allow"
      Action   = "lambda:InvokeFunction"
      Resource = "arn:aws:lambda:us-west-2:123456789012:function:camosur-converse"
    }
    error_message = "The instance may invoke the proxy and nothing else."
  }

  assert {
    condition = one([
      for statement in jsondecode(aws_iam_role_policy.instance.policy).Statement : statement if statement.Sid == "ReplicateDatabase"
      ]) == {
      Sid      = "ReplicateDatabase"
      Effect   = "Allow"
      Action   = ["s3:GetBucketLocation", "s3:ListBucket", "s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
      Resource = ["arn:aws:s3:::camosur-data-123456789012", "arn:aws:s3:::camosur-data-123456789012/*"]
    }
    error_message = "Replication reaches the data bucket only, with the actions Litestream documents; the brain publishes and reads under out through the same grant."
  }
}

run "data_bucket_keeps_every_version_a_week_and_cannot_be_destroyed" {
  command = plan

  assert {
    condition     = aws_s3_bucket.data.bucket == "camosur-data-123456789012" && !aws_s3_bucket.data.force_destroy
    error_message = "The data bucket is camosur-data-<account> and refuses to empty itself on destroy."
  }

  assert {
    condition     = one(aws_s3_bucket_versioning.data.versioning_configuration).status == "Enabled" && one(one(aws_s3_bucket_lifecycle_configuration.data.rule).noncurrent_version_expiration).noncurrent_days == 7
    error_message = "The data bucket is versioned and expires noncurrent versions after 7 days."
  }

  assert {
    condition     = aws_s3_bucket_public_access_block.data.block_public_acls && aws_s3_bucket_public_access_block.data.block_public_policy && aws_s3_bucket_public_access_block.data.ignore_public_acls && aws_s3_bucket_public_access_block.data.restrict_public_buckets
    error_message = "The data bucket blocks all public access."
  }

  assert {
    condition     = one(one(aws_s3_bucket_server_side_encryption_configuration.data.rule).apply_server_side_encryption_by_default).sse_algorithm == "AES256"
    error_message = "The data bucket encrypts at rest."
  }
}

run "brain_alarms_read_log_metric_filters" {
  command = plan

  assert {
    condition = alltrue([
      for filter in [aws_cloudwatch_log_metric_filter.brain_errors, aws_cloudwatch_log_metric_filter.reflect_errors, aws_cloudwatch_log_metric_filter.brain_ticks] :
      filter.log_group_name == aws_cloudwatch_log_group.relay.name
    ])
    error_message = "Every brain filter reads the log group both sides ship to."
  }

  assert {
    condition     = aws_cloudwatch_log_metric_filter.brain_errors.pattern == "[date, time, level = \"ERROR\", logger = \"brain\", ...]" && aws_cloudwatch_log_metric_filter.reflect_errors.pattern == "[date, time, level = \"ERROR\", logger = \"brain.reflect\", ...]" && aws_cloudwatch_log_metric_filter.brain_ticks.pattern == "[date, time, level = \"INFO\", logger = \"brain\", message = \"tick\", ...]"
    error_message = "The patterns are space-delimited on the logger name, so brain does not match brain.reflect."
  }

  assert {
    condition     = aws_cloudwatch_metric_alarm.brain_errors.alarm_name == "camosur-brain-errors" && aws_cloudwatch_metric_alarm.reflect_errors.alarm_name == "camosur-reflect-errors" && aws_cloudwatch_metric_alarm.brain_errors.metric_name == "BrainErrors" && aws_cloudwatch_metric_alarm.reflect_errors.metric_name == "ReflectErrors"
    error_message = "The error alarms keep their names and read the filters' metrics."
  }

  assert {
    condition     = aws_cloudwatch_metric_alarm.brain_silent.metric_name == "BrainTicks" && aws_cloudwatch_metric_alarm.brain_silent.treat_missing_data == "breaching" && aws_cloudwatch_metric_alarm.brain_silent.period * aws_cloudwatch_metric_alarm.brain_silent.evaluation_periods == 900 && aws_cloudwatch_metric_alarm.brain_silent.comparison_operator == "LessThanThreshold" && aws_cloudwatch_metric_alarm.brain_silent.threshold == 1
    error_message = "The brain is silent when 15 minutes pass with no tick line, and missing data counts as silence."
  }
}

run "model_errors_alarm_reads_converse_failures" {
  command = plan

  assert {
    condition     = aws_cloudwatch_log_metric_filter.model_errors.log_group_name == aws_cloudwatch_log_group.relay.name && aws_cloudwatch_log_metric_filter.model_errors.pattern == "[date, time, level = \"WARNING\", logger = \"brain.llm\", event = \"converse\", result = \"result=error\", ...]"
    error_message = "The model-errors filter matches WARNING converse lines from brain.llm that report result=error."
  }

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.model_errors.metric_name == aws_cloudwatch_log_metric_filter.model_errors.metric_transformation[0].name &&
      aws_cloudwatch_metric_alarm.model_errors.namespace == "camosur" &&
      aws_cloudwatch_metric_alarm.model_errors.threshold == 1 &&
      aws_cloudwatch_metric_alarm.model_errors.period == 300 &&
      aws_cloudwatch_metric_alarm.model_errors.evaluation_periods == 3 &&
      aws_cloudwatch_metric_alarm.model_errors.datapoints_to_alarm == 3 &&
      aws_cloudwatch_metric_alarm.model_errors.treat_missing_data == "notBreaching" &&
      aws_cloudwatch_metric_alarm.model_errors.alarm_actions == aws_cloudwatch_metric_alarm.brain_errors.alarm_actions &&
      aws_cloudwatch_metric_alarm.model_errors.ok_actions == aws_cloudwatch_metric_alarm.brain_errors.ok_actions
    )
    error_message = "The model-errors alarm needs 3 of 3 five-minute periods at or above 1, missing data healthy, and the brain-errors actions."
  }
}

run "status_key_is_write_only" {
  command = plan

  assert {
    condition     = aws_ssm_parameter.status_key.value_wo_version == var.status_key_version
    error_message = "The status key is written through value_wo, versioned for rotation."
  }

  assert {
    condition     = length(regexall("resource \"random_password\"", file("${path.module}/status.tf"))) == 0
    error_message = "The status key is generated by an ephemeral resource, so no random_password lands in state."
  }
}

run "status_key_version_rotates_the_key" {
  command = plan

  variables {
    status_key_version = 2
  }

  assert {
    condition     = aws_ssm_parameter.status_key.value_wo_version == 2
    error_message = "status_key_version sets the write-only version."
  }
}

run "status_key_version_rejects_zero" {
  command = plan

  variables {
    status_key_version = 0
  }

  expect_failures = [var.status_key_version]
}

run "maps_are_served_from_the_data_bucket_and_nothing_else_is" {
  command = plan

  # A mock leaves the data source's id null, so only the looked-up names are
  # testable.
  assert {
    condition     = data.aws_cloudfront_cache_policy.caching_optimized.name == "Managed-CachingOptimized" && data.aws_cloudfront_cache_policy.caching_disabled.name == "Managed-CachingDisabled"
    error_message = "The cache policies are the AWS-managed ones, looked up by name."
  }

  assert {
    condition = (
      anytrue([for o in aws_cloudfront_distribution.this.origin : o.origin_id == "map-s3" && o.origin_access_control_id == "E1MAPOAC12345" && o.domain_name == "camosur-data-123456789012.s3.us-west-2.amazonaws.com"]) &&
      anytrue([for b in aws_cloudfront_distribution.this.ordered_cache_behavior : b.path_pattern == "/map/*" && b.target_origin_id == "map-s3"]) &&
      length([for b in aws_cloudfront_distribution.this.ordered_cache_behavior : b if b.target_origin_id == "map-s3"]) == 1
    )
    error_message = "/map/*, and no other path, reaches the data bucket through the map OAC."
  }

  assert {
    condition = [for s in jsondecode(aws_s3_bucket_policy.data.policy).Statement : s if s.Effect == "Allow"] == [{
      Sid       = "AllowCloudFrontReadMaps"
      Effect    = "Allow"
      Principal = { Service = "cloudfront.amazonaws.com" }
      Action    = "s3:GetObject"
      Resource  = "arn:aws:s3:::camosur-data-123456789012/map/*"
      Condition = { StringEquals = { "AWS:SourceArn" = "arn:aws:cloudfront::123456789012:distribution/EXAMPLE" } }
    }]
    error_message = "The only grant on the data bucket's policy lets this distribution read map/, so the replica is never reachable."
  }

  assert {
    condition     = strcontains(local.litestream_config, "url: s3://camosur-data-123456789012/camosur.db\n") && !startswith("camosur.db", "map/")
    error_message = "The replica path is unchanged and outside map/."
  }
}

run "proxy_lambda_failures_alarm" {
  command = plan

  assert {
    condition = toset([
      for alarm in aws_cloudwatch_metric_alarm.proxy_failures :
      "${alarm.dimensions.FunctionName}:${alarm.metric_name}"
      ]) == toset([
      "camosur-converse:Errors",
      "camosur-converse:Throttles",
      "camosur-weather:Errors",
      "camosur-weather:Throttles",
    ])
    error_message = "Each proxy function alarms on Errors and on Throttles."
  }

  assert {
    condition = alltrue([
      for alarm in aws_cloudwatch_metric_alarm.proxy_failures :
      alarm.namespace == "AWS/Lambda" && alarm.statistic == "Sum" && alarm.threshold == 1 && alarm.treat_missing_data == "notBreaching" && contains(alarm.alarm_actions, var.alarm_topic_arn)
    ])
    error_message = "One failed or throttled invocation reaches the alarm topic; silence does not."
  }
}

run "built_arns_follow_the_partition" {
  command = plan

  variables {
    reverse_dns = true
  }

  override_data {
    target = data.aws_partition.current
    values = { partition = "aws-cn" }
  }

  assert {
    condition = alltrue([
      for arn in flatten([
        [local.status_key_arn],
        values(local.bedrock_profile_arns),
        values(local.bedrock_profiled_model_arns),
        values(local.bedrock_direct_model_arns),
        [for s in jsondecode(aws_iam_role_policy.instance.policy).Statement : s.Resource if contains(["CompleteLaunchHook", "ClaimElasticIp"], s.Sid)],
      ]) : startswith(arn, "arn:aws-cn:")
    ])
    error_message = "Every ARN the module builds carries the partition of the caller."
  }
}

run "a_rejected_release_alarms" {
  command = plan

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.release_rejected.namespace == "camosur" &&
      aws_cloudwatch_metric_alarm.release_rejected.threshold == 1 &&
      aws_cloudwatch_metric_alarm.release_rejected.treat_missing_data == "notBreaching" &&
      aws_cloudwatch_metric_alarm.release_rejected.alarm_actions == toset([var.alarm_topic_arn])
    )
    error_message = "One rejected release reaches the alarm topic."
  }

  assert {
    condition     = strcontains(file("${path.module}/files/relay-sync.sh"), "--metric-name ${aws_cloudwatch_metric_alarm.release_rejected.metric_name} ")
    error_message = "relay-sync.sh publishes the metric the alarm reads."
  }

  assert {
    condition     = strcontains(local.user_data, "readonly METRIC_NAMESPACE=\"camosur\"\n")
    error_message = "The boot run knows the namespace the instance may publish to."
  }
}
