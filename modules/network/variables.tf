variable "name" {
  description = "Name prefix applied to every resource in this module."
  type        = string
}

variable "vpc_cidr" {
  description = "IPv4 CIDR block for the VPC."
  type        = string

  validation {
    condition     = can(cidrnetmask(var.vpc_cidr))
    error_message = "vpc_cidr must be a valid IPv4 CIDR block."
  }
}

variable "azs" {
  description = "Availability Zones to spread the subnets over. Length must match the subnet CIDR lists."
  type        = list(string)

  validation {
    condition     = length(var.azs) >= 2
    error_message = "At least two Availability Zones are required: the ALB and the RDS subnet group both need two."
  }
}

variable "public_subnet_cidrs" {
  description = "One public subnet CIDR per AZ. Holds the ALB and the NAT Gateways."
  type        = list(string)
}

variable "private_subnet_cidrs" {
  description = "One private subnet CIDR per AZ. Holds the application instances."
  type        = list(string)
}

variable "database_subnet_cidrs" {
  description = "One database subnet CIDR per AZ. Holds RDS and has no route to the internet at all."
  type        = list(string)
}

variable "enable_nat_gateway" {
  description = "Create NAT Gateways so private instances can reach the internet for patching. Set to false to drop egress entirely and cut the largest line item in the bill."
  type        = bool
  default     = true
}

variable "single_nat_gateway" {
  description = <<-EOT
    Route every private subnet through one NAT Gateway in the first AZ instead of
    one NAT Gateway per AZ.

    true  - roughly half the NAT cost, but the loss of that AZ removes egress for
            every private subnet in the VPC. Correct for dev.
    false - one NAT Gateway per AZ, so egress survives the loss of an AZ. Correct
            for production, and the reason the prod environment pays twice.
  EOT
  type        = bool
  default     = true
}

variable "enable_flow_logs" {
  description = "Send VPC Flow Logs to CloudWatch Logs. Off by default in dev because log ingestion is billed per GB."
  type        = bool
  default     = false
}

variable "flow_log_retention_days" {
  description = "Retention of the Flow Logs log group, in days."
  type        = number
  default     = 14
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
