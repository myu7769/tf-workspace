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
  default     = "dev"
}

variable "vpc_cidr" {
  description = "VPC CIDR. Dev and prod use different ranges so the two can be peered later without renumbering."
  type        = string
  default     = "10.10.0.0/16"
}

variable "azs" {
  description = "Availability Zones."
  type        = list(string)
  default     = ["ap-northeast-2a", "ap-northeast-2c"]
}

variable "public_subnet_cidrs" {
  description = "Public subnet CIDRs, one per AZ."
  type        = list(string)
  default     = ["10.10.0.0/24", "10.10.1.0/24"]
}

variable "private_subnet_cidrs" {
  description = "Private application subnet CIDRs, one per AZ."
  type        = list(string)
  default     = ["10.10.10.0/24", "10.10.11.0/24"]
}

variable "database_subnet_cidrs" {
  description = "Database subnet CIDRs, one per AZ."
  type        = list(string)
  default     = ["10.10.20.0/24", "10.10.21.0/24"]
}

variable "app_port" {
  description = "Port the application listens on."
  type        = number
  default     = 8080
}

variable "instance_type" {
  description = "EC2 instance type."
  type        = string
  default     = "t4g.micro"
}

variable "db_instance_class" {
  description = "RDS instance class."
  type        = string
  default     = "db.t4g.micro"
}

variable "alb_ingress_cidr_blocks" {
  description = "Source CIDRs allowed to reach the load balancer. Narrow this to your own address for a private demo."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "certificate_arn" {
  description = "ACM certificate ARN for the HTTPS listener. null leaves the demo on plain HTTP."
  type        = string
  default     = null
}

variable "desired_capacity" {
  description = "Application instances to run."
  type        = number
  default     = 1
}

variable "permissions_boundary_arn" {
  description = "IAM permissions boundary for the workload roles this environment creates. Take it from the bootstrap output of the same name. Required when CI applies with the apply role; optional when a human applies with administrator credentials."
  type        = string
  default     = null
}
