# Tier 3: the database.
#
# Security group chain, link 3 of 3:
#   application instances -> RDS on the database port only.
#
# As in the compute module, both halves of the link are created here so that
# the modules form a chain instead of a cycle. The database security group has
# no egress rule of any kind: RDS does not initiate connections for this
# workload, and its subnets have no route to the internet either.
#
# The master password is never written to a variable, a tfvars file or the
# state file. manage_master_user_password hands generation and rotation to
# Secrets Manager and Terraform only ever sees the secret's ARN.

resource "aws_security_group" "database" {
  name_prefix = "${var.name}-db-"
  description = "Database tier. Ingress only from the application security group, no egress."
  vpc_id      = var.vpc_id

  tags = merge(var.tags, {
    Name = "${var.name}-db"
  })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "from_app" {
  security_group_id            = aws_security_group.database.id
  description                  = "Database traffic from the application tier"
  referenced_security_group_id = var.app_security_group_id
  from_port                    = var.port
  to_port                      = var.port
  ip_protocol                  = "tcp"

  tags = var.tags
}

resource "aws_vpc_security_group_egress_rule" "app_to_database" {
  security_group_id            = var.app_security_group_id
  description                  = "Reach the database tier on the database port only"
  referenced_security_group_id = aws_security_group.database.id
  from_port                    = var.port
  to_port                      = var.port
  ip_protocol                  = "tcp"

  tags = var.tags
}

resource "aws_db_subnet_group" "this" {
  name_prefix = "${var.name}-db-"
  subnet_ids  = var.subnet_ids
  description = "Isolated database subnets for ${var.name}"

  tags = merge(var.tags, {
    Name = "${var.name}-db"
  })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_db_parameter_group" "this" {
  name_prefix = "${var.name}-db-"
  family      = "${var.engine}${var.engine_version}"
  description = "Parameter group for ${var.name}"

  tags = var.tags

  lifecycle {
    create_before_destroy = true
  }
}

# Enhanced Monitoring reads from the hypervisor rather than from inside the
# instance, so it needs a role of its own. Created only when the feature is
# switched on, since the role is useless without it.
data "aws_iam_policy_document" "monitoring_assume" {
  count = var.monitoring_interval > 0 ? 1 : 0

  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["monitoring.rds.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "monitoring" {
  count = var.monitoring_interval > 0 ? 1 : 0

  name_prefix          = "${var.name}-rds-mon-"
  assume_role_policy   = data.aws_iam_policy_document.monitoring_assume[0].json
  permissions_boundary = var.permissions_boundary_arn

  tags = var.tags
}

resource "aws_iam_role_policy_attachment" "monitoring" {
  count = var.monitoring_interval > 0 ? 1 : 0

  role       = aws_iam_role.monitoring[0].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonRDSEnhancedMonitoringRole"
}

resource "aws_db_instance" "this" {
  # The suppressions below are all true statements about dev, which runs the
  # cheap configuration on purpose. envs/prod sets Multi-AZ, deletion
  # protection, Performance Insights, Enhanced Monitoring and log exports to
  # their safe values. Checkov reads the module body and cannot see which
  # caller it is evaluating.
  # checkov:skip=CKV_AWS_157: Multi-AZ is on in prod, off in dev; a standby doubles the instance cost and dev need not survive an AZ failure.
  # checkov:skip=CKV_AWS_293: deletion protection is on in prod, off in dev so that make destroy ENV=dev returns the bill to zero.
  # checkov:skip=CKV_AWS_353: Performance Insights is on in prod, off in dev.
  # checkov:skip=CKV_AWS_354: Performance Insights uses the AWS-managed key; a customer-managed key costs about USD 1 per month. performance_insights_kms_key_id exists for accounts that want one.
  # checkov:skip=CKV_AWS_118: Enhanced Monitoring runs at 60s in prod and is off in dev, where the per-metric charge buys nothing.
  # checkov:skip=CKV_AWS_129: engine log exports are set in prod and empty in dev. CloudWatch Logs ingestion is billed per GB.
  identifier_prefix = "${var.name}-db-"

  engine         = var.engine
  engine_version = var.engine_version
  instance_class = var.instance_class
  port           = var.port

  db_name  = var.database_name
  username = var.username

  # No password argument anywhere. RDS generates the credential, stores it in
  # Secrets Manager and rotates it there.
  manage_master_user_password = true

  allocated_storage     = var.allocated_storage
  max_allocated_storage = var.max_allocated_storage > 0 ? var.max_allocated_storage : null
  storage_type          = "gp3"
  storage_encrypted     = true
  kms_key_id            = var.kms_key_id

  db_subnet_group_name   = aws_db_subnet_group.this.name
  parameter_group_name   = aws_db_parameter_group.this.name
  vpc_security_group_ids = [aws_security_group.database.id]
  publicly_accessible    = false

  multi_az                = var.multi_az
  backup_retention_period = var.backup_retention_period
  backup_window           = var.backup_window
  maintenance_window      = var.maintenance_window
  copy_tags_to_snapshot   = true

  # Minor versions are patched in the maintenance window. Major versions are
  # not, because a major upgrade changes behaviour and belongs in a plan a
  # human has read.
  auto_minor_version_upgrade  = true
  allow_major_version_upgrade = false

  performance_insights_enabled    = var.performance_insights_enabled
  performance_insights_kms_key_id = var.performance_insights_enabled ? var.performance_insights_kms_key_id : null

  monitoring_interval = var.monitoring_interval
  monitoring_role_arn = var.monitoring_interval > 0 ? aws_iam_role.monitoring[0].arn : null

  enabled_cloudwatch_logs_exports = var.enabled_cloudwatch_logs_exports

  deletion_protection       = var.deletion_protection
  skip_final_snapshot       = var.skip_final_snapshot
  final_snapshot_identifier = var.skip_final_snapshot ? null : "${var.name}-db-final-${formatdate("YYYYMMDDhhmmss", timestamp())}"
  apply_immediately         = var.apply_immediately

  tags = merge(var.tags, {
    Name = "${var.name}-db"
  })

  lifecycle {
    # The snapshot identifier embeds a timestamp, which would otherwise show up
    # as a diff on every plan.
    ignore_changes = [final_snapshot_identifier]
  }
}
