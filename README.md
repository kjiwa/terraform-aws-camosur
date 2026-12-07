# camosur on AWS

A Terraform module that deploys [camosur](https://github.com/kjiwa/camosur), an IRC chat persona and West Marches D&D game master, on AWS.

The module runs a single Spot EC2 instance over IPv6-only egress (or optional Elastic IPv4 for reverse DNS) with Litestream replicating the SQLite database to a versioned S3 bucket. Because Amazon Bedrock has no IPv6 endpoint, model calls route through a dual-stack Converse proxy Lambda (`files/converse.py`), `!weather` lookups reach the IPv4-only Open-Meteo API through a second Lambda (`files/weather.py`), and an operational status page is served via [terraform-aws-status-page](https://github.com/kjiwa/terraform-aws-status-page).

## Architecture

```mermaid
flowchart LR
  user([Browser]) --> cf[CloudFront]
  r53[Route 53] -.-> cf
  acm[ACM certificate] -.-> cf
  cf -->|/status| statuslambda[Status Lambda]
  cf -.->|/map/*| mapbucket[(S3 Map Bucket)]
  subgraph asg[Auto Scaling group, one Spot instance]
    relay[camosur --only relay]
    brain[camosur --only brain]
    litestream[Litestream]
    db[(WAL SQLite)]
    relay --- db
    brain --- db
    litestream --- db
  end
  relay -->|IPv6 / optional EIP| irc[IRC networks]
  brain -->|dual-stack invoke| converse[Converse Lambda] --> bedrock[Amazon Bedrock]
  brain -->|dual-stack invoke| weather[Weather Lambda] --> openmeteo([Open-Meteo])
  litestream --> databucket[(S3 Data Bucket)]
  scheduler[EventBridge Scheduler] -.->|review set| review[Review Lambda]
  databucket -->|restore| review
  review -->|review/ runs| databucket
  review -.-> bedrock
  cloudfront[CloudFront] -.->|review set, /review/*| reviewpage[Review page Lambda]
  reviewpage -->|report.html| databucket
  apply[terraform apply] --> relaybucket[(S3 Relay Bucket)]
  relaybucket -->|relay-sync timer| asg
```

`terraform apply` uploads the hash-locked `requirements.txt`, `persona.toml`, `relay.json`, and `brain.json` to the relay bucket. `relay-sync.timer` installs the pinned `camosur` release from PyPI into a fresh venv and restarts `litestream`, `relay`, and `brain` when any ETag changes.

## Requirements

- Terraform 1.15 or later and the AWS provider 6.45 or later. The module needs an `aws.us_east_1` provider alias for the CloudFront ACM certificate.
- A public Route 53 hosted zone for `domain_name`. [terraform-aws-keel](https://github.com/kjiwa/terraform-aws-keel)'s `dns` module creates one.
- An SNS topic ARN for `alarm_topic_arn` (for example from keel's `audit` module).
- A hash-locked `requirements` string (containing `camosur[bedrock]` and `litestream-bin`) and a `persona` TOML string.
- EBS default encryption, declared by the caller. The setting is account-wide, so the module does not enable it; declare `aws_ebs_encryption_by_default` in your root, as [examples/minimal](examples/minimal) does. To adopt a setting already in the account, including one that module 0.3.0 or earlier enabled, run `terraform import aws_ebs_encryption_by_default.<name> default` or add an `import` block with `id = "default"`.

## Quickstart

[examples/minimal](examples/minimal) composes the module with keel's `dns`, `audit`, and `finops` modules.

```hcl
module "camosur" {
  source = "git::https://github.com/kjiwa/terraform-aws-camosur.git?ref=v0.8.0"
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  alert_email     = "you@example.org"
  alarm_topic_arn = module.audit.audit_topic_arn
  domain_name     = "example.org"
  owner_handle    = "alice"
  timezone        = "UTC"
  disclosure      = "auto"
  disclosure_note = "AI bot - https://camosur.com"

  requirements = file("${path.module}/requirements.txt")
  persona      = file("${path.module}/persona.toml")

  networks = {
    irc = {
      servers     = [{ host = "irc.example.org", port = 6697, tls = true }]
      nicks       = ["camosur", "camosur_"]
      realname    = "camosur"
      owner_masks = ["alice!*@example.com"]
    }
  }

  routes = {
    banter     = { model_id = "global.anthropic.claude-haiku-4-5-20251001-v1:0", speaks = true, max_output_tokens = 300 }
    guard      = { model_id = "us.amazon.nova-lite-v1:0", speaks = false, max_output_tokens = 30 }
    reflection = { model_id = "us.amazon.nova-pro-v1:0", speaks = false, max_output_tokens = 4000 }
  }

  budget = {
    usd_per_day    = 0.50
    usd_per_month  = 5.00
    soft_ratio     = 0.8
    lines_per_hour = 30
  }
}
```

## Review job

Setting `review` (default `null`, nothing created) runs `files/review.py` daily from EventBridge Scheduler in `timezone`:

- It installs the relay bucket's hash-locked `requirements.txt` into `/tmp`, so the job runs the `camosur` release the instance runs; the lock must pin `camosur` 0.10.0 or later.
- It restores the Litestream replica, runs `camosur review` on the copy and writes the run under `review/` in the data bucket. It never touches the live database. Runs expire after 90 days.
- A `review` entry in `routes` names the judge; without it the job measures and writes the artifact with no judge. The role may invoke only that route's model.
- The brain imports new runs from `review/` through the instance's existing grant over the data bucket (`brain.json` gains a `review` table naming the bucket), and the function's `Errors` and `Throttles` alarm to `alarm_topic_arn`.
- With `review` set, `https://<domain_name>/review/<run>?t=<token>` serves that run's `report.html` through a second Lambda (`${name}-review-page`) behind the distribution's `/review/*` behavior. The token is `<expiry>.<hex HMAC-SHA256>` under the status key, over `review/<run>\n<expiry>`, so it opens one run and a status token does not open it. Responses send `Cache-Control: no-store`, `Referrer-Policy: no-referrer` and a CSP that allows only inline styles and data images, plus the report's hashed scripts and same-origin requests when its `script-hashes` object metadata holds only `'sha256-...'` sources; the function never logs the query string.
- The page answers checks: `POST /review/<run>/answer?t=<token>` with JSON `{"check": <positive int>, "verdict": "yes"|"no"}` (at most 256 bytes, header `x-amz-content-sha256` set to the body's SHA-256, which CloudFront OAC requires for a POST to a Lambda URL) puts `review/answers/<check>.json` holding `{check, verdict, run}` in the data bucket and returns 204. The brain applies and deletes it. The page role may put objects only under `review/answers/`. camosur 0.11.0 or later renders the page and polls the answers. A repeated answer for a check overwrites its object, and a failed write answers 503. The `/review/*` behavior allows all HTTP methods at CloudFront (the only method set that includes POST); the function answers 405 to every method but GET, HEAD and POST, and accepts a POST only as a signed answer.
- `schedule` is an EventBridge Scheduler `cron(...)` or `rate(...)` expression. The other settings are the `[review]` table of camosur's configuration.

## Status page and maps

- `https://<domain_name>/` serves the operational status page (`files/status/plugin.py`), authenticated via a signed token generated by `/msg <nick> status` using the SSM parameter `/<name>/status-key`.
- The key is write-only and never enters state. To rotate it, raise `status_key_version` and apply. Every issued status link stops working.
- When `map.enabled = true`, open West Marches campaigns publish `<url>/<network>/<campaign>/map.html` under `/map/*` via CloudFront OAC.

## Security and limits

- `prevent_destroy` on the Litestream data bucket stops `terraform destroy` by design.
- Egress is IPv6 on `443` and `6697`, plus `443` to S3 through the gateway endpoint. `reverse_dns = true` provisions an Elastic IP for the PTR and adds IPv4 egress on `6697`.
- The one inbound rule beyond SSH from the endpoint is `113` from the IRC servers of a network with `ident = true`.
- EC2 Instance Connect Endpoint is the only SSH path; no SSH port is opened to the internet.

## Contributing and security

See [CONTRIBUTING.md](CONTRIBUTING.md) and [SECURITY.md](SECURITY.md). Licensed under the Apache License 2.0 ([LICENSE](LICENSE)).

## Module reference

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
| ---- | ------- |
| terraform | >= 1.15 |
| archive | >= 2.7 |
| aws | >= 6.45 |
| dns | >= 3.4 |
| random | >= 3.7 |

## Resources

| Name | Type |
| ---- | ---- |
| [aws_acm_certificate.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/acm_certificate) | resource |
| [aws_acm_certificate_validation.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/acm_certificate_validation) | resource |
| [aws_autoscaling_group.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/autoscaling_group) | resource |
| [aws_autoscaling_lifecycle_hook.launching](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/autoscaling_lifecycle_hook) | resource |
| [aws_cloudfront_distribution.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudfront_distribution) | resource |
| [aws_cloudfront_function.edge](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudfront_function) | resource |
| [aws_cloudfront_origin_access_control.map](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudfront_origin_access_control) | resource |
| [aws_cloudfront_origin_access_control.review_page](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudfront_origin_access_control) | resource |
| [aws_cloudfront_origin_request_policy.review_page](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudfront_origin_request_policy) | resource |
| [aws_cloudfront_response_headers_policy.review_page](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudfront_response_headers_policy) | resource |
| [aws_cloudfront_response_headers_policy.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudfront_response_headers_policy) | resource |
| [aws_cloudwatch_log_group.converse](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_log_group) | resource |
| [aws_cloudwatch_log_group.relay](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_log_group) | resource |
| [aws_cloudwatch_log_group.review](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_log_group) | resource |
| [aws_cloudwatch_log_group.review_page](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_log_group) | resource |
| [aws_cloudwatch_log_group.weather](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_log_group) | resource |
| [aws_cloudwatch_log_metric_filter.brain_errors](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_log_metric_filter) | resource |
| [aws_cloudwatch_log_metric_filter.brain_ticks](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_log_metric_filter) | resource |
| [aws_cloudwatch_log_metric_filter.model_errors](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_log_metric_filter) | resource |
| [aws_cloudwatch_log_metric_filter.reflect_errors](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_log_metric_filter) | resource |
| [aws_cloudwatch_metric_alarm.brain_errors](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_metric_alarm) | resource |
| [aws_cloudwatch_metric_alarm.brain_silent](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_metric_alarm) | resource |
| [aws_cloudwatch_metric_alarm.model_errors](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_metric_alarm) | resource |
| [aws_cloudwatch_metric_alarm.proxy_failures](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_metric_alarm) | resource |
| [aws_cloudwatch_metric_alarm.reflect_errors](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_metric_alarm) | resource |
| [aws_cloudwatch_metric_alarm.spend_hard](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_metric_alarm) | resource |
| [aws_cloudwatch_metric_alarm.spend_soft](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_metric_alarm) | resource |
| [aws_cloudwatch_query_definition.relay_ctcp](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_query_definition) | resource |
| [aws_cloudwatch_query_definition.relay_errors](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_query_definition) | resource |
| [aws_ec2_instance_connect_endpoint.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/ec2_instance_connect_endpoint) | resource |
| [aws_egress_only_internet_gateway.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/egress_only_internet_gateway) | resource |
| [aws_eip.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eip) | resource |
| [aws_eip_domain_name.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eip_domain_name) | resource |
| [aws_iam_instance_profile.instance](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_instance_profile) | resource |
| [aws_iam_role.converse](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.instance](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.review](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.review_page](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.review_scheduler](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.weather](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role_policy.converse](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy.instance](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy.review](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy.review_page](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy.review_scheduler](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy.weather](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_internet_gateway.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/internet_gateway) | resource |
| [aws_lambda_function.review](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lambda_function) | resource |
| [aws_lambda_function.review_page](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lambda_function) | resource |
| [aws_lambda_function.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lambda_function) | resource |
| [aws_lambda_function.weather](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lambda_function) | resource |
| [aws_lambda_function_event_invoke_config.review](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lambda_function_event_invoke_config) | resource |
| [aws_lambda_function_url.review_page](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lambda_function_url) | resource |
| [aws_lambda_permission.review_page](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lambda_permission) | resource |
| [aws_lambda_permission.review_page_invoke_function](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lambda_permission) | resource |
| [aws_launch_template.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/launch_template) | resource |
| [aws_route.ipv4_egress](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/route) | resource |
| [aws_route.ipv6_egress](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/route) | resource |
| [aws_route53_record.alias_a](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/route53_record) | resource |
| [aws_route53_record.alias_aaaa](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/route53_record) | resource |
| [aws_route53_record.cert_validation](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/route53_record) | resource |
| [aws_route53_record.eip_a](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/route53_record) | resource |
| [aws_route_table.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/route_table) | resource |
| [aws_route_table_association.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/route_table_association) | resource |
| [aws_s3_bucket.data](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket) | resource |
| [aws_s3_bucket.map](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket) | resource |
| [aws_s3_bucket.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket) | resource |
| [aws_s3_bucket_lifecycle_configuration.data](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_lifecycle_configuration) | resource |
| [aws_s3_bucket_policy.data](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_policy) | resource |
| [aws_s3_bucket_policy.map](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_policy) | resource |
| [aws_s3_bucket_policy.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_policy) | resource |
| [aws_s3_bucket_public_access_block.data](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_public_access_block) | resource |
| [aws_s3_bucket_public_access_block.map](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_public_access_block) | resource |
| [aws_s3_bucket_public_access_block.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_public_access_block) | resource |
| [aws_s3_bucket_server_side_encryption_configuration.data](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_server_side_encryption_configuration) | resource |
| [aws_s3_bucket_server_side_encryption_configuration.map](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_server_side_encryption_configuration) | resource |
| [aws_s3_bucket_server_side_encryption_configuration.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_server_side_encryption_configuration) | resource |
| [aws_s3_bucket_versioning.data](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_versioning) | resource |
| [aws_s3_object.brain_config](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_object) | resource |
| [aws_s3_object.config](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_object) | resource |
| [aws_s3_object.persona](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_object) | resource |
| [aws_s3_object.requirements](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_object) | resource |
| [aws_scheduler_schedule.review](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/scheduler_schedule) | resource |
| [aws_security_group.eice](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group) | resource |
| [aws_security_group.relay](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group) | resource |
| [aws_ssm_parameter.status_key](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/ssm_parameter) | resource |
| [aws_subnet.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/subnet) | resource |
| [aws_vpc.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc) | resource |
| [aws_vpc_endpoint.s3](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc_endpoint) | resource |
| [aws_vpc_security_group_egress_rule.eice_ssh_to_relay](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc_security_group_egress_rule) | resource |
| [aws_vpc_security_group_egress_rule.relay_https_ipv6](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc_security_group_egress_rule) | resource |
| [aws_vpc_security_group_egress_rule.relay_irc_ipv4](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc_security_group_egress_rule) | resource |
| [aws_vpc_security_group_egress_rule.relay_irc_ipv6](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc_security_group_egress_rule) | resource |
| [aws_vpc_security_group_egress_rule.relay_s3](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc_security_group_egress_rule) | resource |
| [aws_vpc_security_group_ingress_rule.relay_ident_ipv4](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc_security_group_ingress_rule) | resource |
| [aws_vpc_security_group_ingress_rule.relay_ident_ipv6](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc_security_group_ingress_rule) | resource |
| [aws_vpc_security_group_ingress_rule.relay_ssh_from_eice](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc_security_group_ingress_rule) | resource |
| [archive_file.converse](https://registry.terraform.io/providers/hashicorp/archive/latest/docs/data-sources/file) | data source |
| [archive_file.review](https://registry.terraform.io/providers/hashicorp/archive/latest/docs/data-sources/file) | data source |
| [archive_file.review_page](https://registry.terraform.io/providers/hashicorp/archive/latest/docs/data-sources/file) | data source |
| [archive_file.weather](https://registry.terraform.io/providers/hashicorp/archive/latest/docs/data-sources/file) | data source |
| [aws_availability_zones.available](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/availability_zones) | data source |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |
| [aws_cloudfront_cache_policy.caching_disabled](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/cloudfront_cache_policy) | data source |
| [aws_cloudfront_cache_policy.caching_optimized](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/cloudfront_cache_policy) | data source |
| [aws_ec2_managed_prefix_list.s3](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/ec2_managed_prefix_list) | data source |
| [aws_iam_policy_document.bucket](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.data_bucket](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.map_bucket](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_partition.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/partition) | data source |
| [aws_region.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region) | data source |
| [aws_route53_zone.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/route53_zone) | data source |
| [aws_ssm_parameter.al2023](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/ssm_parameter) | data source |
| [dns_a_record_set.ident](https://registry.terraform.io/providers/hashicorp/dns/latest/docs/data-sources/a_record_set) | data source |
| [dns_aaaa_record_set.ident](https://registry.terraform.io/providers/hashicorp/dns/latest/docs/data-sources/aaaa_record_set) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| alarm\_topic\_arn | SNS topic ARN that receives AMI updater, spend-cap, brain/reflection error and proxy Lambda alarms. | `string` | n/a | yes |
| alert\_email | Email address that receives audit, cost and relay-connection alerts. | `string` | n/a | yes |
| budget | Brain spend caps in USD and the hourly line limit; the soft alarm fires at usd\_per\_day * soft\_ratio. | ```object({ usd_per_day = number usd_per_month = number soft_ratio = number lines_per_hour = number })``` | n/a | yes |
| disclosure | Default disclosure mode across networks: `auto` appends disclosure\_note when a speaking route's model vendor requires disclosure, and `on` always appends it. | `string` | n/a | yes |
| disclosure\_note | Default text appended to the realname in parentheses when disclosure applies. | `string` | n/a | yes |
| domain\_name | Apex domain delegated to the Route 53 zone. | `string` | n/a | yes |
| networks | IRC networks the relay connects to, keyed by network name; each carries servers and optional nick, realname, owner, ident, botlist, and disclosure overrides. | ```map(object({ servers = list(object({ host = string port = optional(number) tls = optional(bool) fingerprint = optional(string) })) nicks = optional(list(string)) realname = optional(string) ident = optional(bool, false) disclosure = optional(string) disclosure_note = optional(string) owner_masks = optional(list(string)) owner_accounts = optional(list(string), []) sasl_username = optional(string) sasl_password_env = optional(string) botlist = optional(bool, false) maintainer = optional(string) description = optional(string) botlist_commands = optional(list(string)) ignore_prefixes = optional(list(string)) default_chattiness = optional(string) link_titles = optional(bool) calendars = optional(list(string)) }))``` | n/a | yes |
| owner\_handle | Handle of the owner the brain trusts across all networks. | `string` | n/a | yes |
| persona | TOML text of the persona.toml configuration uploaded to the relay bucket. | `string` | n/a | yes |
| requirements | Hash-locked pip requirements text (camosur[bedrock] and litestream-bin) installed on the instance. | `string` | n/a | yes |
| routes | Brain model routes by name; banter and guard (plus reflection when enabled) are required, west\_marches opens the West Marches table, and prices default via genai-prices when omitted. | ```map(object({ model_id = string speaks = bool max_output_tokens = number input_usd_per_mtok = optional(number) output_usd_per_mtok = optional(number) max_context_tokens = optional(number) }))``` | n/a | yes |
| timezone | IANA timezone that the brain schedule and daily spend are kept in. | `string` | n/a | yes |
| calendars | Default cultural observance calendars across networks (US, CA, GB, AU, INTL). | `list(string)` | `[]` | no |
| catchup | Half-lives for the catch-up remark score: age in hours and later lines in the room. | ```object({ age_half_life_hours = optional(number, 12) lines_half_life = optional(number, 14) })``` | `{}` | no |
| default\_chattiness | Default chattiness level (0-5 or silent..lively) for newly joined or unset channels. | `string` | `"normal"` | no |
| ignore\_prefixes | Literal command prefixes ignored by chat when unclaimed by any activity. | `list(string)` | ```[ "!", "." ]``` | no |
| link\_titles | Whether chat fetches titles for HTTPS links in lines it replies to. | `bool` | `true` | no |
| map | Settings for publishing the D&D hex map to S3 and CloudFront under /map/*. | ```object({ enabled = optional(bool, false) style = optional(string, "plain") image_model = optional(string, "") usd_per_image = optional(number, 0.04) })``` | `{}` | no |
| name | Name prefix for the deployment's AWS resources, CloudWatch namespace, and log group. | `string` | `"camosur"` | no |
| nicks | Default ordered IRC nicknames across networks unless overridden per network. | `list(string)` | `[]` | no |
| owner\_masks | Default owner hostmasks across networks unless overridden per network. | `list(string)` | `[]` | no |
| realname | Default IRC realname across networks unless overridden per network. | `string` | `""` | no |
| reflection | Nightly reflection schedule and lookback limits. | ```object({ enabled = optional(bool, true) at = optional(string, "04:30") lookback_hours = optional(number, 26) max_events = optional(number, 1500) })``` | `{}` | no |
| reverse\_dns | Whether the relay connects over a public IPv4 Elastic IP whose PTR is camosur.<domain\_name>, which costs a public IPv4 address. | `bool` | `false` | no |
| review | Daily review job that measures the room, judges candidate slips and tunes chattiness; null creates nothing. The judge runs when routes has a review route. | ```object({ schedule = optional(string, "cron(45 4 * * ? *)") checks_per_day = optional(number, 3) trust = optional(number, 0.9) max_calls = optional(number, 30) requests_per_minute = optional(number, 10) chattiness_floor = optional(string, "quiet") chattiness_ceiling = optional(string, "lively") })``` | `null` | no |
| slap | Settings for the !slap activity: random classic trout probability and per-channel cooldown in seconds. | ```object({ trout_chance = optional(number, 0.15) cooldown_seconds = optional(number, 15) })``` | `{}` | no |
| status\_key\_version | Version of the status page signing key. Raise it to write a fresh key, which invalidates every issued status link. | `number` | `1` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| asg\_name | Auto Scaling group running the relay. |
| bucket\_arn | ARN of the relay bucket. |
| bucket\_name | Bucket holding the relay release, requirements, and rendered configs. |
| cloudfront\_domain | CloudFront distribution domain name. |
| data\_bucket\_arn | ARN of the Litestream data bucket. |
| data\_bucket\_name | Bucket holding the Litestream SQLite replica. |
| instance\_role\_arn | IAM role ARN of the relay instance. |
| instance\_role\_name | IAM role name of the relay instance. |
| map\_bucket\_name | Bucket holding published D&D hex maps, when enabled. |
| status\_url | Public HTTPS URL of the status page. |
<!-- END_TF_DOCS -->
