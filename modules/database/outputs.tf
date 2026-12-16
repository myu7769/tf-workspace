output "security_group_id" {
  description = "ID of the database security group."
  value       = aws_security_group.database.id
}

output "endpoint" {
  description = "Connection endpoint, host and port."
  value       = aws_db_instance.this.endpoint
}

output "address" {
  description = "Hostname of the instance."
  value       = aws_db_instance.this.address
}

output "port" {
  description = "Port the instance listens on."
  value       = aws_db_instance.this.port
}

output "identifier" {
  description = "Instance identifier."
  value       = aws_db_instance.this.identifier
}

output "master_user_secret_arn" {
  description = "ARN of the Secrets Manager secret holding the generated master credential. Grant the application role read access to this; the password itself never enters Terraform state."
  value       = try(aws_db_instance.this.master_user_secret[0].secret_arn, null)
}

output "subnet_group_name" {
  description = "Name of the DB subnet group."
  value       = aws_db_subnet_group.this.name
}
