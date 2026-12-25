# canary_enabled is false: the relay publishes SiteUp every minute, and the
# alarm reads silence as down. planned_causes is empty: any outage counts,
# including an instance refresh. Ten bad minutes alarm, as the relay's
# reconnects span several.
module "availability" {
  source = "git::https://github.com/kjiwa/terraform-aws-status-page.git//modules/availability?ref=7ae32b62eeb3896169348570a73b2c4d2bebd6a2" # v0.18.0

  name_prefix      = local.name
  metric_namespace = local.name
  primary_domain   = var.domain_name
  asg_name         = aws_autoscaling_group.this.name
  alert_email      = var.alert_email
  active           = true
  canary_enabled   = false
  planned_causes   = []
  site_down_alarm  = { evaluation_periods = 10, datapoints_to_alarm = 10 }
}

module "host_alarms" {
  source = "git::https://github.com/kjiwa/terraform-aws-status-page.git//modules/host-alarms?ref=7ae32b62eeb3896169348570a73b2c4d2bebd6a2" # v0.18.0

  name_prefix                       = local.name
  metric_namespace                  = local.name
  alarm_topic_arn                   = module.availability.sns_topic_arn
  episodes_log_group_name           = module.availability.episodes_log_group_name
  spot_interruptions_log_group_name = module.availability.spot_interruptions_log_group_name
  backup_enabled                    = false
  host_metrics_enabled              = false
}

resource "aws_cloudwatch_metric_alarm" "spend_soft" {
  alarm_name          = "${local.name}-spend-soft"
  alarm_description   = "The brain has spent ${local.soft_ratio * 100}% of its daily cap."
  namespace           = local.name
  metric_name         = "SpendToday"
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = local.usd_per_day * local.soft_ratio
  treat_missing_data  = "notBreaching"
  alarm_actions       = [var.alarm_topic_arn]
  ok_actions          = [var.alarm_topic_arn]
}

resource "aws_cloudwatch_metric_alarm" "spend_hard" {
  alarm_name          = "${local.name}-spend-hard"
  alarm_description   = "The brain has reached its daily spend cap and stays silent until the day rolls over."
  namespace           = local.name
  metric_name         = "SpendToday"
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = local.usd_per_day
  treat_missing_data  = "notBreaching"
  alarm_actions       = [var.alarm_topic_arn]
  ok_actions          = [var.alarm_topic_arn]
}

# relay-sync publishes it: the running release stays, and a replacement instance
# cannot boot until the inputs pass.
resource "aws_cloudwatch_metric_alarm" "release_rejected" {
  alarm_name          = "${local.name}-release-rejected"
  alarm_description   = "camosur check rejects the uploaded release; the relay-sync stream in ${aws_cloudwatch_log_group.relay.name} says why."
  namespace           = local.name
  metric_name         = "ReleaseRejected"
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = 1
  treat_missing_data  = "notBreaching"
  alarm_actions       = [var.alarm_topic_arn]
  ok_actions          = [var.alarm_topic_arn]
}

resource "aws_cloudwatch_metric_alarm" "proxy_failures" {
  for_each = local.proxy_failure_alarms

  alarm_name          = "${each.value.function_name}-${lower(each.value.metric_name)}"
  alarm_description   = "${each.value.function_name} reported Lambda ${each.value.metric_name}."
  namespace           = "AWS/Lambda"
  metric_name         = each.value.metric_name
  dimensions          = { FunctionName = each.value.function_name }
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = 1
  treat_missing_data  = "notBreaching"
  alarm_actions       = [var.alarm_topic_arn]
  ok_actions          = [var.alarm_topic_arn]
}

# Brain log lines carry the logger's name after the level. A space-delimited
# pattern matches it exactly, so "brain" does not catch "brain.reflect".
resource "aws_cloudwatch_log_metric_filter" "brain_errors" {
  name           = "${local.name}-brain-errors"
  log_group_name = aws_cloudwatch_log_group.relay.name
  pattern        = "[date, time, level = \"ERROR\", logger = \"brain\", ...]"

  metric_transformation {
    name      = "BrainErrors"
    namespace = local.name
    value     = "1"
  }
}

resource "aws_cloudwatch_log_metric_filter" "model_errors" {
  name           = "${local.name}-model-errors"
  log_group_name = aws_cloudwatch_log_group.relay.name
  pattern        = "[date, time, level = \"WARNING\", logger = \"brain.llm\", event = \"converse\", result = \"result=error\", ...]"

  metric_transformation {
    name      = "ModelErrors"
    namespace = local.name
    value     = "1"
  }
}

resource "aws_cloudwatch_log_metric_filter" "reflect_errors" {
  name           = "${local.name}-reflect-errors"
  log_group_name = aws_cloudwatch_log_group.relay.name
  pattern        = "[date, time, level = \"ERROR\", logger = \"brain.reflect\", ...]"

  metric_transformation {
    name      = "ReflectErrors"
    namespace = local.name
    value     = "1"
  }
}

resource "aws_cloudwatch_log_metric_filter" "brain_ticks" {
  name           = "${local.name}-brain-ticks"
  log_group_name = aws_cloudwatch_log_group.relay.name
  pattern        = "[date, time, level = \"INFO\", logger = \"brain\", message = \"tick\", ...]"

  metric_transformation {
    name      = "BrainTicks"
    namespace = local.name
    value     = "1"
  }
}

resource "aws_cloudwatch_metric_alarm" "brain_errors" {
  alarm_name          = "${local.name}-brain-errors"
  alarm_description   = "The brain has logged errors for 15 minutes."
  namespace           = local.name
  metric_name         = aws_cloudwatch_log_metric_filter.brain_errors.metric_transformation[0].name
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 3
  datapoints_to_alarm = 3
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = 1
  treat_missing_data  = "notBreaching"
  alarm_actions       = [var.alarm_topic_arn]
  ok_actions          = [var.alarm_topic_arn]
}

resource "aws_cloudwatch_metric_alarm" "model_errors" {
  alarm_name          = "${local.name}-model-errors"
  alarm_description   = "Model calls have failed for 15 minutes."
  namespace           = local.name
  metric_name         = aws_cloudwatch_log_metric_filter.model_errors.metric_transformation[0].name
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 3
  datapoints_to_alarm = 3
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = 1
  treat_missing_data  = "notBreaching"
  alarm_actions       = [var.alarm_topic_arn]
  ok_actions          = [var.alarm_topic_arn]
}

resource "aws_cloudwatch_metric_alarm" "reflect_errors" {
  alarm_name          = "${local.name}-reflect-errors"
  alarm_description   = "The nightly reflection errored."
  namespace           = local.name
  metric_name         = aws_cloudwatch_log_metric_filter.reflect_errors.metric_transformation[0].name
  statistic           = "Sum"
  period              = 86400
  evaluation_periods  = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = 1
  treat_missing_data  = "notBreaching"
  alarm_actions       = [var.alarm_topic_arn]
  ok_actions          = [var.alarm_topic_arn]
}

# A stopped brain logs nothing, so silence is the signal.
resource "aws_cloudwatch_metric_alarm" "brain_silent" {
  alarm_name          = "${local.name}-brain-silent"
  alarm_description   = "The brain has logged no tick for 15 minutes."
  namespace           = local.name
  metric_name         = aws_cloudwatch_log_metric_filter.brain_ticks.metric_transformation[0].name
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 3
  datapoints_to_alarm = 3
  comparison_operator = "LessThanThreshold"
  threshold           = 1
  treat_missing_data  = "breaching"
  alarm_actions       = [var.alarm_topic_arn]
  ok_actions          = [var.alarm_topic_arn]
}

# The relay and the brain ship their logs here through boto3's dual-stack
# endpoint, the one an IPv6-only instance can reach.
resource "aws_cloudwatch_log_group" "relay" {
  name              = "/${local.name}/relay"
  retention_in_days = 30

  tags = {
    Name = "${local.name}-relay"
  }
}

resource "aws_cloudwatch_query_definition" "relay_errors" {
  name            = "${local.name}/relay-errors"
  log_group_names = [aws_cloudwatch_log_group.relay.name]

  query_string = <<-EOT
    fields @timestamp, @message
    | filter @message like /ERROR|WARNING/
    | sort @timestamp desc
    | limit 100
  EOT
}

resource "aws_cloudwatch_query_definition" "relay_ctcp" {
  name            = "${local.name}/relay-ctcp-by-command"
  log_group_names = [aws_cloudwatch_log_group.relay.name]

  query_string = <<-EOT
    parse @message "ctcp command=* replied=*" as command, replied
    | filter ispresent(command)
    | stats count(*) as requests by command, replied
    | sort requests desc
  EOT
}
