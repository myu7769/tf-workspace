# Production environment.
#
# Same four modules as envs/dev, different answers to every availability
# question. Each difference below costs money, and the comment says what the
# money buys.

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

  # One NAT Gateway per AZ: roughly USD 0.118 per hour for two in
  # ap-northeast-2 instead of USD 0.059, before data processing. What the
  # second one buys is AZ-independent egress. With a single NAT Gateway, an
  # outage in the AZ that hosts it stops every private subnet in the VPC from
  # patching, pulling images or calling AWS APIs, including the instances in
  # the healthy AZ. That is a VPC-wide failure caused by a single-AZ event,
  # which is exactly the failure mode a multi-AZ design exists to avoid.
  single_nat_gateway = false

  # Flow Logs are the first thing anyone asks for during an incident or an
  # audit, and they cannot be turned on retroactively for traffic that already
  # happened.
  enable_flow_logs        = true
  flow_log_retention_days = 90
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

  # A stray `terraform destroy` against production should fail, loudly, before
  # it takes the entry point down.
  deletion_protection = true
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

  min_size         = var.min_size
  max_size         = var.max_size
  desired_capacity = var.desired_capacity

  # One-minute metrics, because five-minute metrics make an alert arrive after
  # the incident is already over.
  enable_detailed_monitoring = true
}

module "database" {
  source = "../../modules/database"

  name       = local.name
  vpc_id     = module.network.vpc_id
  subnet_ids = module.network.database_subnet_ids

  app_security_group_id = module.compute.security_group_id
  instance_class        = var.db_instance_class

  permissions_boundary_arn = var.permissions_boundary_arn

  # A synchronous standby in a second AZ. Doubles the instance cost and turns
  # an AZ failure from an outage into a failover of a minute or two.
  multi_az = true

  # Seven days of automated backups, which is also seven days of point-in-time
  # recovery.
  backup_retention_period = 7

  deletion_protection = true
  skip_final_snapshot = false

  # Changes wait for the maintenance window rather than restarting the database
  # the moment someone merges.
  apply_immediately = false

  performance_insights_enabled = true

  # Hypervisor-level metrics at one-minute resolution. The in-guest view that
  # CloudWatch gives for free cannot see steal time or the real disk queue.
  monitoring_interval = 60

  # The two logs that get asked for during an incident. The audit log is
  # deliberately left off: it is high volume and only earns its cost once there
  # is a compliance requirement naming it.
  enabled_cloudwatch_logs_exports = ["error", "slowquery"]
}

# Production has no business serving plain HTTP. certificate_arn still has a
# null default, because the account this repository targets does not exist yet
# and a required variable would stop `terraform validate` in CI from running at
# all. A check block is the middle ground: the plan succeeds, and it says so
# every single time.
check "https_listener_is_configured" {
  assert {
    condition     = var.certificate_arn != null
    error_message = "envs/prod has no certificate_arn, so the load balancer serves plain HTTP on port 80. Set certificate_arn to an ACM certificate before this is applied for anything real. See the README, 'What still blocks a first apply'."
  }
}
