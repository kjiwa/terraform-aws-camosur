resource "aws_autoscaling_group" "this" {
  name = "${local.name}-relay"

  # The instance role's policy, the S3 objects, the data bucket's policy and the
  # proxy function must exist before the first launch; Terraform infers no
  # ordering from the launch template to them.
  depends_on = [
    aws_iam_role_policy.instance,
    aws_s3_object.persona,
    aws_s3_object.requirements,
    aws_s3_object.config,
    aws_s3_object.brain_config,
    aws_s3_bucket_policy.data,
    aws_lambda_function.this,
  ]

  min_size            = 1
  max_size            = 1
  desired_capacity    = 1
  vpc_zone_identifier = [for subnet in aws_subnet.this : subnet.id]

  # A rebalance would run a second instance, and so a second Litestream writer.
  capacity_rebalance = false

  mixed_instances_policy {
    launch_template {
      # The base specification is required; every override names its own.
      launch_template_specification {
        launch_template_id = aws_launch_template.this["x86_64"].id
        version            = aws_launch_template.this["x86_64"].latest_version
      }

      dynamic "override" {
        for_each = local.type_architectures
        content {
          instance_type = override.key

          launch_template_specification {
            launch_template_id = aws_launch_template.this[override.value].id
            version            = aws_launch_template.this[override.value].latest_version
          }
        }
      }
    }

    instances_distribution {
      spot_allocation_strategy                 = "price-capacity-optimized"
      on_demand_base_capacity                  = 0
      on_demand_percentage_above_base_capacity = 0
    }
  }

  tag {
    key                 = "Name"
    value               = local.name
    propagate_at_launch = true
  }

  instance_refresh {
    strategy = "Rolling"
    preferences {
      min_healthy_percentage = local.refresh_preferences.min_healthy_percentage
      max_healthy_percentage = local.refresh_preferences.max_healthy_percentage
      skip_matching          = true
      instance_warmup        = local.refresh_preferences.instance_warmup
    }
  }
}

# A separate resource: initial_lifecycle_hook is applied only when the ASG is
# created. On a first create the first instance can launch before the hook exists.
resource "aws_autoscaling_lifecycle_hook" "launching" {
  name                   = local.lifecycle_hook_name
  autoscaling_group_name = aws_autoscaling_group.this.name
  lifecycle_transition   = "autoscaling:EC2_INSTANCE_LAUNCHING"
  heartbeat_timeout      = 900
  default_result         = "ABANDON"
}
