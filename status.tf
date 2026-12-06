locals {
  status_key_parameter = "/${local.name}/status-key"
  status_auth_header   = "X-Camosur-Token"
  status_token_key     = "camosur-token"

  # Where the brain publishes the page's sections, in the relay bucket.
  status_object = "status/sections.json"

  # Built from known parts, not the parameter's arn: the policies embedding it
  # must not wait on the parameter.
  status_key_arn = "arn:${data.aws_partition.current.partition}:ssm:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:parameter${local.status_key_parameter}"

  status_plugin_environment = {
    STATUS_KEY_PARAMETER = local.status_key_parameter
    STATUS_BUCKET        = aws_s3_bucket.this.id
    STATUS_OBJECT        = local.status_object
  }

  status_plugin_policy = {
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ReadStatusKey"
        Effect   = "Allow"
        Action   = "ssm:GetParameter"
        Resource = local.status_key_arn
      },
      {
        Sid      = "ReadSections"
        Effect   = "Allow"
        Action   = "s3:GetObject"
        Resource = "${aws_s3_bucket.this.arn}/${local.status_object}"
      },
    ]
  }
}

# Write-only: the key never enters plan or state. Rotate by raising
# value_wo_version, which writes a fresh key on the next apply.
ephemeral "random_password" "status_key" {
  length  = 48
  special = false
}

resource "aws_ssm_parameter" "status_key" {
  name             = local.status_key_parameter
  type             = "SecureString"
  value_wo         = ephemeral.random_password.status_key.result
  value_wo_version = var.status_key_version
}

module "status" {
  source = "git::https://github.com/kjiwa/terraform-aws-status-page.git//modules/status?ref=ed7d8cfb428b70b25d6a72e1049242415e07f2b9" # v0.13.0

  name_prefix      = local.name
  icon_svg         = file("${path.module}/files/logo.svg")
  bucket_name      = "${replace(var.domain_name, ".", "-")}-status"
  auth_header      = local.status_auth_header
  distribution_arn = aws_cloudfront_distribution.this.arn
  asg_name         = aws_autoscaling_group.this.name

  episodes_log_group           = module.availability.episodes_log_group_name
  spot_interruptions_log_group = module.availability.spot_interruptions_log_group_name
  siteup_metric_namespace      = local.name

  spot_enabled = true

  # A new account's concurrency quota can be too low to reserve any.
  reserved_concurrency = -1

  plugin_dir         = "${path.module}/files/status"
  plugin_environment = local.status_plugin_environment
  plugin_policy_json = jsonencode(local.status_plugin_policy)

  config_js = templatefile("${path.module}/files/status-config.js.tpl", {
    auth_header = local.status_auth_header
    token_key   = local.status_token_key
  })
}
