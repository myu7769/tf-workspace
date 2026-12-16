output "security_group_id" {
  description = "ID of the ALB security group. The compute module hangs the ALB egress rule off this."
  value       = aws_security_group.alb.id
}

output "target_group_arn" {
  description = "ARN of the target group the Auto Scaling group registers into."
  value       = aws_lb_target_group.this.arn
}

output "arn" {
  description = "ARN of the load balancer."
  value       = aws_lb.this.arn
}

output "dns_name" {
  description = "Public DNS name of the load balancer. This is the demo URL."
  value       = aws_lb.this.dns_name
}

output "zone_id" {
  description = "Hosted zone ID of the load balancer, for a Route 53 alias record."
  value       = aws_lb.this.zone_id
}

output "url" {
  description = "Ready-made URL for the demo."
  value       = var.certificate_arn == null ? "http://${aws_lb.this.dns_name}" : "https://${aws_lb.this.dns_name}"
}
