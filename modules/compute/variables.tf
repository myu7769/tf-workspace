variable "name" {
  description = "Name prefix applied to every resource in this module."
  type        = string
}

variable "vpc_id" {
  description = "VPC the instances live in."
  type        = string
}

variable "subnet_ids" {
  description = "Private subnet IDs. Instances must never be placed in a public subnet."
  type        = list(string)
}

variable "instance_type" {
  description = "EC2 instance type. t4g.micro is Graviton, the cheapest burstable family."
  type        = string
  default     = "t4g.micro"
}

variable "ami_architecture" {
  description = "CPU architecture of the AMI to resolve. Must match instance_type: t4g is arm64, t3 is x86_64."
  type        = string
  default     = "arm64"

  validation {
    condition     = contains(["arm64", "x86_64"], var.ami_architecture)
    error_message = "ami_architecture must be arm64 or x86_64."
  }
}

variable "ami_id" {
  description = "Explicit AMI ID. null resolves the current Amazon Linux 2023 image from SSM Parameter Store, which is reproducible without hardcoding an ID that rots."
  type        = string
  default     = null
}

variable "app_port" {
  description = "Port the application listens on. The only port the ALB may reach."
  type        = number
  default     = 8080
}

variable "alb_security_group_id" {
  description = "Security group of the load balancer. Source of the only ingress rule on the instances."
  type        = string
}

variable "target_group_arn" {
  description = "Target group the Auto Scaling group registers instances into."
  type        = string
}

variable "min_size" {
  description = "Minimum number of instances."
  type        = number
  default     = 1
}

variable "max_size" {
  description = "Maximum number of instances."
  type        = number
  default     = 2
}

variable "desired_capacity" {
  description = "Instances to run now. Each one is billed per hour."
  type        = number
  default     = 1
}

variable "health_check_grace_period" {
  description = "Seconds before the Auto Scaling group starts honouring ELB health checks on a new instance."
  type        = number
  default     = 120
}

variable "root_volume_size" {
  description = "Root EBS volume size in GiB. 30 GiB is the monthly free-tier allowance across all volumes."
  type        = number
  default     = 8
}

variable "user_data" {
  description = "Cloud-init user data. null installs the bundled placeholder health endpoint so the target group can go healthy without an application."
  type        = string
  default     = null
}

variable "enable_detailed_monitoring" {
  description = "One-minute CloudWatch metrics instead of five. Billed per metric, so off by default."
  type        = bool
  default     = false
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
