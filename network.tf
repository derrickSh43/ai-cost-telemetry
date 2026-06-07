resource "aws_vpc" "telemetry" {
  cidr_block           = var.vpc_cidr
  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = {
    Name = "${local.name_prefix}-vpc"
  }
}

resource "aws_subnet" "private" {
  count = length(var.private_subnet_cidrs)

  vpc_id                  = aws_vpc.telemetry.id
  cidr_block              = var.private_subnet_cidrs[count.index]
  availability_zone       = data.aws_availability_zones.available.names[count.index]
  map_public_ip_on_launch = false

  tags = {
    Name = "${local.name_prefix}-private-${count.index + 1}"
  }
}

resource "aws_db_subnet_group" "ledger" {
  name       = "${local.name_prefix}-ledger"
  subnet_ids = aws_subnet.private[*].id

  tags = {
    Name = "${local.name_prefix}-ledger"
  }
}

resource "aws_security_group" "rds_ledger" {
  name                   = "${local.name_prefix}-rds-ledger"
  description            = "Private access boundary for the AI cost ledger"
  vpc_id                 = aws_vpc.telemetry.id
  revoke_rules_on_delete = true

  egress = []

  tags = {
    Name = "${local.name_prefix}-rds-ledger"
  }
}
