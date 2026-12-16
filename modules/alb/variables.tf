variable "name" {
  description = "Name prefix applied to every resource in this module."
  type        = string
}

variable "vpc_id" {
  description = "VPC the load balancer and its target group live in."
  type        = string
}

variable "subnet_ids" {
  description = "Public subnet IDs, at least two in different AZs."
  type        = list(string)
}

variable "app_port" {
  description = "Port the application listens on. The only port the ALB is allowed to reach on the instances."
  type        = number
  default     = 8080
}

variable "ingress_cidr_blocks" {
  description = <<-EOT
    Source CIDRs allowed to reach the listeners. This is the one place in the
    whole stack where 0.0.0.0/0 is legitimate: the ALB is the public entry
    point. Narrow it to an office range for a private demo.
  EOT
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "certificate_arn" {
  description = <<-EOT
    ACM certificate for the HTTPS listener.

    Set    - port 443 serves traffic and port 80 only issues a 301 redirect to it.
    null   - no certificate exists yet, so port 80 forwards to the target group.
             Acceptable for a demo without a domain, never for production.
  EOT
  type        = string
  default     = null
}

variable "ssl_policy" {
  description = "ELB security policy for the HTTPS listener. TLS 1.2 is the floor."
  type        = string
  default     = "ELBSecurityPolicy-TLS13-1-2-2021-06"
}

variable "health_check_path" {
  description = "Path the target group polls for health."
  type        = string
  default     = "/"
}

variable "health_check_matcher" {
  description = "HTTP status codes counted as healthy."
  type        = string
  default     = "200-399"
}

variable "deletion_protection" {
  description = "Block `terraform destroy` from removing the load balancer. On in production, off in dev so teardown actually works."
  type        = bool
  default     = false
}

variable "idle_timeout" {
  description = "Seconds an idle connection is held open."
  type        = number
  default     = 60
}

variable "access_logs_bucket" {
  description = "S3 bucket for ALB access logs. null disables access logging, which keeps the demo free of per-GB storage charges."
  type        = string
  default     = null
}

variable "access_logs_prefix" {
  description = "Key prefix for ALB access logs."
  type        = string
  default     = "alb"
}

variable "tags" {
  description = "Tags merged into every resource in this module."
  type        = map(string)
  default     = {}
}
