module "dns" {
  source = "git::https://github.com/kjiwa/terraform-aws-keel.git//modules/dns?ref=468f70d4badd254fb0bad2c5557c80c39a7f05ce" # v0.5.0

  name_prefix = "camosur"
  domains     = { (var.domain_name) = { dnssec = true } }
}

module "audit" {
  source = "git::https://github.com/kjiwa/terraform-aws-keel.git//modules/audit?ref=468f70d4badd254fb0bad2c5557c80c39a7f05ce" # v0.5.0

  name_prefix            = "camosur"
  metric_namespace       = "CamosurAudit"
  alert_email            = var.alert_email
  kms_encryption_enabled = false
  log_retention_days     = 90
}

module "finops" {
  source = "git::https://github.com/kjiwa/terraform-aws-keel.git//modules/finops?ref=468f70d4badd254fb0bad2c5557c80c39a7f05ce" # v0.5.0

  name_prefix        = "camosur"
  alert_email        = var.alert_email
  monthly_budget_usd = 15
}

# Account-wide, so the root owns it rather than the module.
resource "aws_ebs_encryption_by_default" "this" {
  enabled = true
}

module "camosur" {
  source = "../.."
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  depends_on = [module.dns]

  alert_email     = var.alert_email
  alarm_topic_arn = module.audit.audit_topic_arn
  domain_name     = var.domain_name
  owner_handle    = "alice"
  timezone        = "UTC"
  disclosure      = "auto"
  disclosure_note = "AI bot - https://camosur.com"

  requirements = file("${path.module}/requirements.txt")
  persona      = file("${path.module}/persona.example.toml")

  networks = {
    irc = {
      servers     = [{ host = var.irc_server, port = 6697, tls = true }]
      nicks       = ["camosur", "camosur_"]
      realname    = "camosur"
      owner_masks = [var.owner_mask]
    }
  }

  routes = {
    banter = {
      model_id          = "global.anthropic.claude-haiku-4-5-20251001-v1:0"
      speaks            = true
      max_output_tokens = 300
    }
    guard = {
      model_id          = "us.amazon.nova-lite-v1:0"
      speaks            = false
      max_output_tokens = 30
    }
    reflection = {
      model_id          = "us.amazon.nova-pro-v1:0"
      speaks            = false
      max_output_tokens = 4000
    }
  }

  budget = {
    usd_per_day    = 0.50
    usd_per_month  = 5.00
    soft_ratio     = 0.8
    lines_per_hour = 30
  }
}
