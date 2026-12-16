# camosur on AWS

A Terraform module that deploys [camosur](https://github.com/kjiwa/camosur), an IRC chat persona, on AWS. With [margrave](https://github.com/kjiwa/margrave) (`margrave[camosur]`) in its requirements it is also a West Marches D&D game master.

The module runs a single Spot EC2 instance over IPv6-only egress (or optional Elastic IPv4 for reverse DNS) with Litestream replicating the SQLite database to a versioned S3 bucket. Because Amazon Bedrock has no IPv6 endpoint, model calls route through a dual-stack Converse proxy Lambda (`files/converse.py`), `!weather` lookups reach the IPv4-only Open-Meteo API through a second Lambda (`files/weather.py`), and an operational status page is served via [terraform-aws-status-page](https://github.com/kjiwa/terraform-aws-status-page).

## Architecture

```mermaid
flowchart LR
  user([Browser]) --> cf[CloudFront]
  r53[Route 53] -.-> cf
  acm[ACM certificate] -.-> cf
  cf -->|/status| statuslambda[Status Lambda]
  cf -->|/map/*| databucket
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
  brain -->|status/, map/, review/| databucket
  statuslambda -->|status/| databucket
  scheduler[EventBridge Scheduler] -.->|review_schedule| review[Review Lambda]
  databucket -->|restore| review
  review -->|review/ runs| databucket
  review -.-> converse
  cf -.->|review_schedule, /review/*| reviewpage[Review page Lambda]
  reviewpage -->|report.html| databucket
  apply[terraform apply] --> relaybucket[(S3 Relay Bucket)]
  relaybucket -->|relay-sync timer| asg
```

`terraform apply` uploads the hash-locked `requirements.txt`, `persona.toml` and `camosur.json` to the relay bucket. When any ETag changes, `relay-sync.timer` installs the pinned `camosur` release from PyPI into a fresh venv and runs `camosur check` on the new config with it. Only a release that passes is activated and restarts `litestream`, `relay` and `brain`.

## Requirements

- Terraform 1.15 or later and the AWS provider 6.45 or later. The module needs an `aws.us_east_1` provider alias for the CloudFront ACM certificate.
- A public Route 53 hosted zone for `domain_name`. [terraform-aws-keel](https://github.com/kjiwa/terraform-aws-keel)'s `dns` module creates one.
- An SNS topic ARN for `alarm_topic_arn` (for example from keel's `audit` module).
- A hash-locked `requirements` string (containing `camosur[bedrock]` 0.13.0 or later and `litestream-bin`) and a `persona` TOML string.
- EBS default encryption, declared by the caller. The setting is account-wide, so the module does not enable it; declare `aws_ebs_encryption_by_default` in your root, as [examples/minimal](examples/minimal) does. To adopt a setting already in the account, including one that module 0.3.0 or earlier enabled, run `terraform import aws_ebs_encryption_by_default.<name> default` or add an `import` block with `id = "default"`.

## Quickstart

[examples/minimal](examples/minimal) composes the module with keel's `dns`, `audit`, and `finops` modules.

```hcl
module "camosur" {
  source = "git::https://github.com/kjiwa/terraform-aws-camosur.git?ref=v0.10.1"
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  alert_email     = "you@example.org"
  alarm_topic_arn = module.audit.audit_topic_arn
  domain_name     = "example.org"

  requirements = file("${path.module}/requirements.txt")
  persona      = file("${path.module}/persona.toml")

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
```

## Configuration

The [`config`](variables.tf) variable is camosur's own configuration, in the keys and defaults of [camosur.example.toml](https://github.com/kjiwa/camosur/blob/main/runner/camosur.example.toml) written as HCL.

- Terraform checks only what the variable states. `camosur check` validates the rest on the instance before a release is activated.
- A rejected release leaves the running one in place and raises the `<name>-release-rejected` alarm; the `relay-sync` stream of the `/<name>/relay` log group says why. A replacement instance cannot boot on it: its launch is abandoned and retried until the inputs pass, so fix them as soon as the alarm fires.
- The spend alarms follow `budget.usd_per_day` and `budget.soft_ratio`, the review schedule `timezone`, and the ident ingress rules each network's `ident` and `servers`.
- A network's `channels` and an always-on schedule are first-run seeds: each is written to the database only when it holds none.
- A network with `sasl_username` takes its password from the SecureString parameter `/<name>/sasl/<network>`, which you create and own: `aws ssm put-parameter --name /<name>/sasl/<network> --type SecureString --value <password>`. The password never enters Terraform state, user data or a file: the relay reads it at each start into the variable camosur expects, and does not start without it.
- `journal-ship.timer` sends the journals of `relay-sync`, `litestream`, `camosur-restore`, `relay`, `brain` and the boot script (`cloud-final`) to `<host>/<unit>` streams of the `/<name>/relay` log group every five minutes, and once more when a boot fails.

## Review job

Setting `review_schedule` (default `null`, nothing created) runs `files/review.py` from EventBridge Scheduler:

- It installs the relay bucket's hash-locked `requirements.txt` into `/tmp`, so the job runs the `camosur` release the instance runs.
- It restores the Litestream replica, runs `camosur review` on the copy and writes the run under `review/` in the data bucket. It never touches the live database. Runs expire after 90 days.
- It reads the instance's `camosur.json`. `config.routes.review` names the judge, called through the Converse proxy; without it the job measures and writes the artifact with no judge, and its role may not invoke the proxy. `config.review` holds the job's settings.
- The brain imports new runs from `review/`, and the function's `Errors` and `Throttles` alarm to `alarm_topic_arn`.
- `https://<domain_name>/review/<run>?t=<token>` serves that run's `report.html` through a second Lambda (`${name}-review-page`) behind the distribution's `/review/*` behavior. The token is `<expiry>.<hex HMAC-SHA256>` under the status key, over `review/<run>\n<expiry>`, so it opens one run and a status token does not open it. Responses send `Cache-Control: no-store`, `Referrer-Policy: no-referrer` and a CSP that allows only inline styles and data images, plus the report's hashed scripts and same-origin requests when its `script-hashes` object metadata holds only `'sha256-...'` sources; the function never logs the query string.
- The page answers checks: `POST /review/<run>/answer?t=<token>` with JSON `{"check": <positive int>, "verdict": "yes"|"no"}` (at most 256 bytes, header `x-amz-content-sha256` set to the body's SHA-256, which CloudFront OAC requires for a POST to a Lambda URL) puts `review/answers/<check>.json` holding `{check, verdict, run}` in the data bucket and returns 204. The brain applies and deletes it. The page role may put objects only under `review/answers/`. A repeated answer for a check overwrites its object, and a failed write answers 503. The `/review/*` behavior allows all HTTP methods at CloudFront (the only method set that includes POST); the function answers 405 to every method but GET, HEAD and POST, and accepts a POST only as a signed answer.

## Status page and maps

- `https://<domain_name>/` serves the operational status page (`files/status/plugin.py`), authenticated via a signed token generated by `/msg <nick> status` using the SSM parameter `/<name>/status-key`.
- The key is write-only and never enters state. To rotate it, raise `status_key_version` and apply. Every issued status link stops working.
- margrave's West Marches campaigns publish `https://<domain_name>/map/<network>/<campaign>/map.html`. CloudFront reads the data bucket's `map/` prefix through an origin access control; the bucket policy grants it nothing else, so the database replica beside it is not reachable.

## Security and limits

- `prevent_destroy` on the data bucket stops `terraform destroy` by design.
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
| [aws_cloudwatch_metric_alarm.release_rejected](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_metric_alarm) | resource |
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
| [aws_s3_bucket.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket) | resource |
| [aws_s3_bucket_lifecycle_configuration.data](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_lifecycle_configuration) | resource |
| [aws_s3_bucket_policy.data](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_policy) | resource |
| [aws_s3_bucket_policy.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_policy) | resource |
| [aws_s3_bucket_public_access_block.data](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_public_access_block) | resource |
| [aws_s3_bucket_public_access_block.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_public_access_block) | resource |
| [aws_s3_bucket_server_side_encryption_configuration.data](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_server_side_encryption_configuration) | resource |
| [aws_s3_bucket_server_side_encryption_configuration.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_server_side_encryption_configuration) | resource |
| [aws_s3_bucket_versioning.data](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_versioning) | resource |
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
| [aws_partition.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/partition) | data source |
| [aws_region.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region) | data source |
| [aws_route53_zone.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/route53_zone) | data source |
| [aws_ssm_parameter.al2023](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/ssm_parameter) | data source |
| [dns_a_record_set.ident](https://registry.terraform.io/providers/hashicorp/dns/latest/docs/data-sources/a_record_set) | data source |
| [dns_aaaa_record_set.ident](https://registry.terraform.io/providers/hashicorp/dns/latest/docs/data-sources/aaaa_record_set) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| alarm\_topic\_arn | SNS topic ARN that receives AMI updater, spend-cap, rejected-release, brain/reflection error and Lambda alarms. | `string` | n/a | yes |
| alert\_email | Email address that receives audit, cost and relay-connection alerts. | `string` | n/a | yes |
| config | camosur configuration, in the keys of camosur.example.toml, rendered as camosur.json: networks and routes.banter are required, every route names a Bedrock model, and the module sets out, db, persona, family, pages and aws. | `any` | n/a | yes |
| domain\_name | Apex domain delegated to the Route 53 zone. | `string` | n/a | yes |
| persona | TOML text of the persona.toml uploaded beside camosur.json. | `string` | n/a | yes |
| requirements | Hash-locked pip requirements text (camosur[bedrock] 0.13.0 or later and litestream-bin) installed on the instance and by the review job. | `string` | n/a | yes |
| name | Name prefix for the deployment's AWS resources, CloudWatch namespace, and log group. | `string` | `"camosur"` | no |
| reverse\_dns | Whether the relay connects over a public IPv4 Elastic IP whose PTR is camosur.<domain\_name>, which costs a public IPv4 address. | `bool` | `false` | no |
| review\_schedule | EventBridge Scheduler cron(...) or rate(...) expression for the daily review job and its page, evaluated in config.timezone (default UTC); null creates neither. | `string` | `null` | no |
| status\_key\_version | Version of the status page signing key. Raise it to write a fresh key, which invalidates every issued status link. | `number` | `1` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| asg\_name | Auto Scaling group running the relay. |
| bucket\_arn | ARN of the relay bucket. |
| bucket\_name | Bucket holding the requirements, camosur.json and the persona. |
| cloudfront\_domain | CloudFront distribution domain name. |
| data\_bucket\_arn | ARN of the data bucket. |
| data\_bucket\_name | Bucket holding the Litestream SQLite replica and the published status, map and review files. |
| instance\_role\_arn | IAM role ARN of the relay instance. |
| instance\_role\_name | IAM role name of the relay instance. |
| status\_url | Public HTTPS URL of the status page. |
<!-- END_TF_DOCS -->
