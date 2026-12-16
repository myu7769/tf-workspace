output "security_group_id" {
  description = "ID of the application security group. The database module hangs the egress half of link 3 off this."
  value       = aws_security_group.instance.id
}

output "autoscaling_group_name" {
  description = "Name of the Auto Scaling group."
  value       = aws_autoscaling_group.this.name
}

output "launch_template_id" {
  description = "ID of the launch template."
  value       = aws_launch_template.this.id
}

output "iam_role_name" {
  description = "Name of the instance role, for attaching application-specific policies from the root module."
  value       = aws_iam_role.instance.name
}

output "ami_id" {
  description = "AMI the launch template resolved to."
  value       = local.ami_id
}
