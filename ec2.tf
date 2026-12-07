# EBS default encryption is account-wide, so the caller's root owns it. Destroying
# it here would turn it off.
removed {
  from = aws_ebs_encryption_by_default.this

  lifecycle {
    destroy = false
  }
}

# Seeds image_id when the launch templates are created. The ami-updater then
# advances it through new template versions, and image_id is ignored so that
# Terraform does not revert them.
data "aws_ssm_parameter" "al2023" {
  for_each = local.architectures

  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-${each.key}"
}

# The instance claims the address at boot; the PTR needs the forward A record
# first. Toggling reverse_dns or ident changes user_data and camosur.json, so it
# costs one instance refresh and one reconnect.
resource "aws_eip" "this" {
  count = var.reverse_dns ? 1 : 0

  domain = "vpc"

  tags = {
    Name = local.name
  }

  depends_on = [aws_internet_gateway.this]
}

resource "aws_eip_domain_name" "this" {
  count = var.reverse_dns ? 1 : 0

  allocation_id = aws_eip.this[0].id
  domain_name   = "camosur.${var.domain_name}"

  depends_on = [aws_route53_record.eip_a]
}

# One template per architecture: the image is the only difference.
resource "aws_launch_template" "this" {
  for_each = local.architectures

  name_prefix   = "${local.name}-${each.key}-"
  image_id      = data.aws_ssm_parameter.al2023[each.key].value
  ebs_optimized = true

  iam_instance_profile {
    arn = aws_iam_instance_profile.instance.arn
  }

  vpc_security_group_ids = [aws_security_group.relay.id]

  # No key_name: the EICE pushes an ephemeral key per session.

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size           = 8
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  user_data = base64encode(join("", [templatefile("${path.module}/files/user_data.sh.tftpl", {
    region              = data.aws_region.current.region
    bucket              = aws_s3_bucket.this.id
    namespace           = local.name
    asg_name            = "${local.name}-relay"
    lifecycle_hook_name = local.lifecycle_hook_name
    relay_env           = base64encode(local.relay_env)
    sync_script         = base64encode(file("${path.module}/files/relay-sync.sh"))
    eip_allocation_id   = local.eip_allocation_id
    relay_unit          = base64encode(local.relay_unit)
    brain_unit          = base64encode(local.brain_unit)
    restore_unit        = base64encode(local.restore_unit)
    litestream_unit     = base64encode(local.litestream_unit)
    litestream_config   = base64encode(local.litestream_config)
    sync_unit           = base64encode(file("${path.module}/files/relay-sync.service"))
    sync_timer          = base64encode(file("${path.module}/files/relay-sync.timer"))
  }), file("${path.module}/files/boot.sh")]))

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  monitoring {
    enabled = false
  }

  # Standard, not unlimited: an idle relay must never run up surplus-credit charges.
  credit_specification {
    cpu_credits = "standard"
  }

  tag_specifications {
    resource_type = "instance"
    tags = {
      Name = local.name
    }
  }

  tag_specifications {
    resource_type = "volume"
    tags = {
      Name = "${local.name}-root"
    }
  }

  lifecycle {
    create_before_destroy = true
    ignore_changes        = [image_id]
  }
}
