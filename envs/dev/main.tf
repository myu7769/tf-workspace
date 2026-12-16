# Dev environment.
#
# Every cost-bearing choice here is the cheap one. The differences against
# envs/prod are the point of splitting the two: single NAT Gateway, single-AZ
# database, no deletion protection and no final snapshot, so that
# `make destroy ENV=dev` really does take the bill back to zero.

locals {
  name = "${var.project}-${var.environment}"
}

module "network" {
  source = "../../modules/network"

  name                  = local.name
  vpc_cidr              = var.vpc_cidr
  azs                   = var.azs
  public_subnet_cidrs   = var.public_subnet_cidrs
  private_subnet_cidrs  = var.private_subnet_cidrs
  database_subnet_cidrs = var.database_subnet_cidrs

  enable_nat_gateway       = true
  permissions_boundary_arn = var.permissions_boundary_arn

  # One NAT Gateway for the whole VPC. Two cost about USD 0.118 per hour before
  # any data processing; one halves that. The price is that losing AZ a takes
  # egress away from the private subnets in every AZ, so instances in AZ c
  # cannot patch or reach AWS APIs even though they are still serving traffic.
  # Acceptable in dev. See envs/prod, where this is false.
  single_nat_gateway = true

  # Flow Logs are billed per GB ingested. Off in dev, on in prod.
  enable_flow_logs = false
}

module "alb" {
  source = "../../modules/alb"

  name       = local.name
  vpc_id     = module.network.vpc_id
  subnet_ids = module.network.public_subnet_ids

  app_port            = var.app_port
  ingress_cidr_blocks = var.alb_ingress_cidr_blocks
  certificate_arn     = var.certificate_arn
  health_check_path   = "/"

  # Off so that teardown is not blocked by a flag nobody remembers setting.
  deletion_protection = false
}

module "compute" {
  source = "../../modules/compute"

  name       = local.name
  vpc_id     = module.network.vpc_id
  subnet_ids = module.network.private_subnet_ids

  instance_type         = var.instance_type
  app_port              = var.app_port
  alb_security_group_id = module.alb.security_group_id
  target_group_arn      = module.alb.target_group_arn

  permissions_boundary_arn = var.permissions_boundary_arn

  min_size         = 1
  max_size         = 2
  desired_capacity = var.desired_capacity
}

module "database" {
  source = "../../modules/database"

  name       = local.name
  vpc_id     = module.network.vpc_id
  subnet_ids = module.network.database_subnet_ids

  app_security_group_id = module.compute.security_group_id
  instance_class        = var.db_instance_class

  permissions_boundary_arn = var.permissions_boundary_arn

  # Single AZ: a standby doubles the instance cost and dev does not need to
  # survive an AZ failure.
  multi_az = false

  # One day of backups is the minimum that still leaves point-in-time recovery
  # usable. Setting it to 0 would be cheaper and would also remove any way to
  # recover from a bad migration.
  backup_retention_period = 1

  deletion_protection = false
  skip_final_snapshot = true
}
