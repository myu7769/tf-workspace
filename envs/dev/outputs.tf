output "vpc_id" {
  description = "ID of the VPC."
  value       = module.network.vpc_id
}

output "alb_url" {
  description = "Open this to see the demo."
  value       = module.alb.url
}

output "nat_gateway_count" {
  description = "NAT Gateways running. Multiply by the hourly rate in the README cost table."
  value       = module.network.nat_gateway_count
}

output "database_endpoint" {
  description = "RDS endpoint. Only reachable from the application security group."
  value       = module.database.endpoint
}

output "database_secret_arn" {
  description = "Secrets Manager ARN holding the generated master credential."
  value       = module.database.master_user_secret_arn
}

output "autoscaling_group_name" {
  description = "Auto Scaling group name, for `aws autoscaling set-desired-capacity --desired-capacity 0` to park the fleet without destroying it."
  value       = module.compute.autoscaling_group_name
}
