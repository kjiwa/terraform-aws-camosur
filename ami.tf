module "ami_updater" {
  source = "git::https://github.com/kjiwa/terraform-aws-keel.git//modules/ami-updater?ref=468f70d4badd254fb0bad2c5557c80c39a7f05ce" # v0.5.0

  name_prefix         = local.name
  asg_name            = aws_autoscaling_group.this.name
  launch_template_ids = { for architecture, template in aws_launch_template.this : architecture => template.id }
  instance_role_arns  = [aws_iam_role.instance.arn]
  alarm_topic_arn     = var.alarm_topic_arn

  # The group's instance_refresh without skip_matching: the updater refreshes
  # only when an instance has to be replaced.
  refresh_preferences = local.refresh_preferences
}
