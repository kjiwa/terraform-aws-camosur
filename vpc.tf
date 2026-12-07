# Local Zones and Wavelength Zones are opt-in and lack some instance types.
data "aws_availability_zones" "available" {
  state = "available"

  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

locals {
  azs = sort(data.aws_availability_zones.available.names)

  ident_hosts = toset(flatten([
    for net in values(var.config.networks) : [
      for server in net.servers : try(server.host, regex("^(.*):[0-9]+$", server)[0], server)
    ] if try(net.ident, false)
  ]))
  ident_ipv6 = toset(flatten([for record in data.dns_aaaa_record_set.ident : record.addrs]))
  ident_ipv4 = toset(flatten([for record in data.dns_a_record_set.ident : record.addrs]))

  # With reverse_dns the relay connects over IPv4, so IPv6 stays egress-only.
  ident_ipv6_direct = local.any_ident && !var.reverse_dns
}

# Resolved at plan time: a changed address shows as a diff, and a server
# without a record fails the plan. With reverse_dns the relay connects over
# IPv4, so only the A records matter.
data "dns_aaaa_record_set" "ident" {
  for_each = var.reverse_dns ? toset([]) : local.ident_hosts

  host = each.key

  lifecycle {
    postcondition {
      condition     = length(self.addrs) > 0
      error_message = "${each.key} has no AAAA record; ident cannot allowlist it."
    }
  }
}

data "dns_a_record_set" "ident" {
  for_each = var.reverse_dns ? local.ident_hosts : toset([])

  host = each.key

  lifecycle {
    postcondition {
      condition     = length(self.addrs) > 0
      error_message = "${each.key} has no A record; ident cannot allowlist it."
    }
  }
}

# The IPv4 block is required by the VPC API and is routed beyond the VPC only
# with reverse_dns.
resource "aws_vpc" "this" {
  cidr_block                       = "10.30.0.0/24"
  assign_generated_ipv6_cidr_block = true
  enable_dns_support               = true
  enable_dns_hostnames             = true

  tags = {
    Name = local.name
  }
}

# One subnet per zone: Spot capacity is a pool per type and zone.
resource "aws_subnet" "this" {
  for_each = { for index, az in local.azs : az => index }

  vpc_id                          = aws_vpc.this.id
  cidr_block                      = cidrsubnet(aws_vpc.this.cidr_block, 4, each.value)
  ipv6_cidr_block                 = cidrsubnet(aws_vpc.this.ipv6_cidr_block, 8, each.value)
  availability_zone               = each.key
  assign_ipv6_address_on_creation = true

  tags = {
    Name = "${local.name}-${each.key}"
  }
}

# Outbound IPv6 only; no inbound, no hourly or per-GB charge. With ident the
# default route uses the internet gateway instead: AWS refuses a second IPv6
# route through it beside an egress-only one, so the security group alone
# decides inbound.
resource "aws_egress_only_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id

  tags = {
    Name = local.name
  }
}

resource "aws_route_table" "this" {
  vpc_id = aws_vpc.this.id

  tags = {
    Name = local.name
  }
}

resource "aws_route_table_association" "this" {
  for_each = aws_subnet.this

  subnet_id      = each.value.id
  route_table_id = aws_route_table.this.id
}

# One of gateway_id / egress_only_gateway_id is always null via local.ident_ipv6_direct.
# tflint-ignore: aws_route_specified_multiple_targets
resource "aws_route" "ipv6_egress" {
  route_table_id              = aws_route_table.this.id
  destination_ipv6_cidr_block = "::/0"
  gateway_id                  = local.ident_ipv6_direct ? aws_internet_gateway.this[0].id : null
  egress_only_gateway_id      = local.ident_ipv6_direct ? null : aws_egress_only_internet_gateway.this.id
}

# The gateway serves reverse_dns, where the Elastic IP is the one address that
# can carry a PTR, and ident, whose inbound queries cannot use the egress-only
# gateway.
resource "aws_internet_gateway" "this" {
  count = var.reverse_dns || local.any_ident ? 1 : 0

  vpc_id = aws_vpc.this.id

  tags = {
    Name = local.name
  }
}

resource "aws_route" "ipv4_egress" {
  count = var.reverse_dns ? 1 : 0

  route_table_id         = aws_route_table.this.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this[0].id
}

# Without IPv4 HTTPS egress, this is how the instance reaches S3 and the
# S3-hosted dnf mirrors.
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.this.id
  service_name      = "com.amazonaws.${data.aws_region.current.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.this.id]

  tags = {
    Name = "${local.name}-s3"
  }
}

# Break-glass SSH: the instance has no inbound path (except tcp/113 from the
# IRC servers with ident) and its role grants no Session Manager access. Billed
# only for open tunnel minutes.
resource "aws_ec2_instance_connect_endpoint" "this" {
  subnet_id          = aws_subnet.this[local.azs[0]].id
  security_group_ids = [aws_security_group.eice.id]
  preserve_client_ip = false

  tags = {
    Name = "${local.name}-eice"
  }
}

resource "aws_security_group" "relay" {
  name        = "${local.name}-relay"
  description = "The relay instance."
  vpc_id      = aws_vpc.this.id

  tags = {
    Name = "${local.name}-relay"
  }
}

resource "aws_vpc_security_group_ingress_rule" "relay_ssh_from_eice" {
  security_group_id            = aws_security_group.relay.id
  description                  = "SSH from the EC2 Instance Connect Endpoint."
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
  referenced_security_group_id = aws_security_group.eice.id
}

data "aws_ec2_managed_prefix_list" "s3" {
  name = "com.amazonaws.${data.aws_region.current.region}.s3"
}

resource "aws_vpc_security_group_ingress_rule" "relay_ident_ipv6" {
  for_each = local.ident_ipv6

  security_group_id = aws_security_group.relay.id
  description       = "Ident query from an IRC server."
  ip_protocol       = "tcp"
  from_port         = 113
  to_port           = 113
  cidr_ipv6         = "${each.value}/128"
}

resource "aws_vpc_security_group_ingress_rule" "relay_ident_ipv4" {
  for_each = local.ident_ipv4

  security_group_id = aws_security_group.relay.id
  description       = "Ident query from an IRC server, to the Elastic IP."
  ip_protocol       = "tcp"
  from_port         = 113
  to_port           = 113
  cidr_ipv4         = "${each.value}/32"
}

resource "aws_vpc_security_group_egress_rule" "relay_s3" {
  security_group_id = aws_security_group.relay.id
  description       = "HTTPS to S3 through the gateway endpoint."
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  prefix_list_id    = data.aws_ec2_managed_prefix_list.s3.id
}

resource "aws_vpc_security_group_egress_rule" "relay_https_ipv6" {
  security_group_id = aws_security_group.relay.id
  description       = "HTTPS over IPv6 to the dual-stack AWS API endpoints and PyPI."
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv6         = "::/0"
}

resource "aws_vpc_security_group_egress_rule" "relay_irc_ipv6" {
  security_group_id = aws_security_group.relay.id
  description       = "IRC over TLS over IPv6."
  ip_protocol       = "tcp"
  from_port         = 6697
  to_port           = 6697
  cidr_ipv6         = "::/0"
}

resource "aws_vpc_security_group_egress_rule" "relay_irc_ipv4" {
  count = var.reverse_dns ? 1 : 0

  security_group_id = aws_security_group.relay.id
  description       = "IRC over TLS over IPv4, from the Elastic IP."
  ip_protocol       = "tcp"
  from_port         = 6697
  to_port           = 6697
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_security_group" "eice" {
  name        = "${local.name}-eice"
  description = "EC2 Instance Connect Endpoint."
  vpc_id      = aws_vpc.this.id

  tags = {
    Name = "${local.name}-eice"
  }
}

resource "aws_vpc_security_group_egress_rule" "eice_ssh_to_relay" {
  security_group_id            = aws_security_group.eice.id
  description                  = "SSH to the relay instance."
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
  referenced_security_group_id = aws_security_group.relay.id
}
