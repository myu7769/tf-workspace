variable "region" {
  description = "AWS region. ap-northeast-2 is Seoul."
  type        = string
  default     = "ap-northeast-2"
}

variable "project" {
  description = "Project name. Used as the prefix for every resource name."
  type        = string
  default     = "tier3"
}

variable "environment" {
  description = "Environment name."
  type        = string
  default     = "prod"
}

variable "vpc_cidr" {
  description = "VPC CIDR. Dev and prod use different ranges so the two can be peered later without renumbering."
  type        = string
  default     = "10.20.0.0/16"
}

variable "azs" {
  description = "Availability Zones."
  type        = list(string)
  default     = ["ap-northeast-2a", "ap-northeast-2c"]
}

variable "public_subnet_cidrs" {
  description = "Public subnet CIDRs, one per AZ."
  type        = list(string)
  default     = ["10.20.0.0/24", "10.20.1.0/24"]
}

variable "private_subnet_cidrs" {
  description = "Private application subnet CIDRs, one per AZ."
  type        = list(string)
  default     = ["10.20.10.0/24", "10.20.11.0/24"]
}

variable "database_subnet_cidrs" {
  description = "Database subnet CIDRs, one per AZ."
  type        = list(string)
  default     = ["10.20.20.0/24", "10.20.21.0/24"]
}

variable "app_port" {
  description = "Port the application listens on."
  type        = number
  default     = 8080
}

variable "instance_type" {
  description = "EC2 instance type."
  type        = string
  default     = "t4g.small"
}

variable "db_instance_class" {
  description = "RDS instance class."
  type        = string
  default     = "db.t4g.small"
}

variable "alb_ingress_cidr_blocks" {
  description = "Source CIDRs allowed to reach the load balancer."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "certificate_arn" {
  description = <<-EOT
    ACM certificate ARN for the HTTPS listener.

    Production has no business serving plain HTTP, so leaving this null is a
    deliberate gap that has to be filled before the first production apply.
    It is a variable rather than a hard requirement only because the account
    this repository targets does not exist yet.
  EOT
  type        = string
  default     = null
}

variable "min_size" {
  description = "Minimum application instances. Two, so the loss of one AZ still leaves a serving instance."
  type        = number
  default     = 2
}

variable "max_size" {
  description = "Maximum application instances."
  type        = number
  default     = 6
}

variable "desired_capacity" {
  description = "Application instances to run."
  type        = number
  default     = 2
}

variable "permissions_boundary_arn" {
  description = "IAM permissions boundary for the workload roles this environment creates. Take it from the bootstrap output of the same name. Required when CI applies with the apply role; optional when a human applies with administrator credentials."
  type        = string
  default     = null
}
