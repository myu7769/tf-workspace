variable "name" {
  description = "Name prefix applied to every resource in this module."
  type        = string
}

variable "vpc_id" {
  description = "VPC the database lives in."
  type        = string
}

variable "subnet_ids" {
  description = "Database subnet IDs, at least two in different AZs. RDS requires a subnet group spanning two AZs even for a single-AZ instance."
  type        = list(string)
}

variable "app_security_group_id" {
  description = "Security group of the application tier. The only source allowed to reach the database port."
  type        = string
}

variable "engine" {
  description = "RDS engine."
  type        = string
  default     = "mysql"
}

variable "engine_version" {
  description = "Engine version. Pinned to a major version so a minor upgrade does not force a replacement plan."
  type        = string
  default     = "8.0"
}

variable "port" {
  description = "Database port. 3306 for MySQL, 5432 for PostgreSQL."
  type        = number
  default     = 3306
}

variable "instance_class" {
  description = "RDS instance class. db.t4g.micro is Graviton and the cheapest class that supports the current engines."
  type        = string
  default     = "db.t4g.micro"
}

variable "allocated_storage" {
  description = "Allocated storage in GiB. 20 GiB is the free-tier allowance."
  type        = number
  default     = 20
}

variable "max_allocated_storage" {
  description = "Upper bound for storage autoscaling. 0 disables autoscaling, which keeps a runaway write from growing the bill."
  type        = number
  default     = 0
}

variable "database_name" {
  description = "Name of the initial database."
  type        = string
  default     = "appdb"
}

variable "username" {
  description = "Master username. The password is never set here: see manage_master_user_password."
  type        = string
  default     = "dbadmin"
}

variable "multi_az" {
  description = "Run a synchronous standby in a second AZ. Doubles the instance cost, so off in dev and on in production."
  type        = bool
  default     = false
}

variable "backup_retention_period" {
  description = "Days of automated backups. 0 disables backups entirely, which also disables point-in-time recovery."
  type        = number
  default     = 1
}

variable "backup_window" {
  description = "Daily backup window in UTC."
  type        = string
  default     = "17:00-18:00"
}

variable "maintenance_window" {
  description = "Weekly maintenance window in UTC."
  type        = string
  default     = "Mon:18:00-Mon:19:00"
}

variable "deletion_protection" {
  description = "Block deletion of the instance. On in production, off in dev so teardown actually works."
  type        = bool
  default     = false
}

variable "skip_final_snapshot" {
  description = "Skip the final snapshot on destroy. true in dev to keep teardown free and quick, false in production."
  type        = bool
  default     = true
}

variable "apply_immediately" {
  description = "Apply changes now instead of during the next maintenance window."
  type        = bool
  default     = false
}

variable "performance_insights_enabled" {
  description = "Enable Performance Insights. Free for seven days of retention on supported classes, but not on every burstable class."
  type        = bool
  default     = false
}

variable "monitoring_interval" {
  description = "Enhanced Monitoring interval in seconds. 0 disables it; anything else is billed through CloudWatch Logs. Any non-zero value also creates the monitoring role RDS needs."
  type        = number
  default     = 0

  validation {
    condition     = contains([0, 1, 5, 10, 15, 30, 60], var.monitoring_interval)
    error_message = "monitoring_interval must be one of 0, 1, 5, 10, 15, 30 or 60."
  }
}

variable "performance_insights_kms_key_id" {
  description = "KMS key for Performance Insights data. null uses the AWS-managed key, which costs nothing."
  type        = string
  default     = null
}

variable "enabled_cloudwatch_logs_exports" {
  description = "Engine logs to ship to CloudWatch Logs. Empty in dev because ingestion is billed per GB; error and slowquery in prod, because those are the two that get asked for during an incident."
  type        = list(string)
  default     = []
}

variable "kms_key_id" {
  description = "KMS key for storage encryption. null uses the AWS-managed aws/rds key, which costs nothing. Storage encryption itself is always on."
  type        = string
  default     = null
}

variable "tags" {
  description = "Tags merged into every resource in this module."
  type        = map(string)
  default     = {}
}

variable "permissions_boundary_arn" {
  description = "IAM permissions boundary applied to every role this module creates. null means no boundary. Required when the role running Terraform is the CI apply role, whose IAM grant only permits creating roles that carry the boundary."
  type        = string
  default     = null
}
