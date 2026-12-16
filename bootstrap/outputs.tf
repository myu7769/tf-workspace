output "state_bucket_name" {
  description = "Name of the state bucket. Put this in each env's backend.hcl and in the TF_STATE_BUCKET repository variable."
  value       = aws_s3_bucket.state.id
}

output "state_bucket_arn" {
  description = "ARN of the state bucket."
  value       = aws_s3_bucket.state.arn
}

output "lock_table_name" {
  description = "Name of the DynamoDB lock table. Put this in each env's backend.hcl and in the TF_LOCK_TABLE repository variable."
  value       = aws_dynamodb_table.lock.name
}

output "github_oidc_provider_arn" {
  description = "ARN of the GitHub Actions OIDC identity provider."
  value       = local.oidc_provider_arn
}

output "github_plan_role_arn" {
  description = "Role ARN for the plan and drift jobs. Set this as the AWS_PLAN_ROLE_ARN repository variable in GitHub."
  value       = aws_iam_role.plan.arn
}

output "github_apply_role_arn" {
  description = "Role ARN for the apply job, null unless create_apply_role is true."
  value       = try(aws_iam_role.apply[0].arn, null)
}

output "backend_hcl" {
  description = "Ready-made backend configuration. Redirect this into envs/dev/backend.hcl and change the key for each environment."
  value       = <<-EOT
    bucket         = "${aws_s3_bucket.state.id}"
    key            = "envs/dev/terraform.tfstate"
    region         = "${data.aws_region.current.name}"
    dynamodb_table = "${aws_dynamodb_table.lock.name}"
    encrypt        = true
  EOT
}

output "workload_permissions_boundary_arn" {
  description = "ARN of the permissions boundary every workload role must carry. Pass it to each environment as permissions_boundary_arn when CI is the one applying. null unless create_apply_role is true."
  value       = try(aws_iam_policy.workload_boundary[0].arn, null)
}

output "github_repository_variables" {
  description = "The three repository variables GitHub Actions needs. Set them under Settings > Secrets and variables > Actions > Variables."
  value = {
    AWS_PLAN_ROLE_ARN = aws_iam_role.plan.arn
    TF_STATE_BUCKET   = aws_s3_bucket.state.id
    TF_LOCK_TABLE     = aws_dynamodb_table.lock.name
  }
}
