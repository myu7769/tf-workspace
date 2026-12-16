variable "region" {
  description = "AWS region for the state bucket and the lock table. Keep the state in the same region as the workloads."
  type        = string
  default     = "ap-northeast-2"
}

variable "project" {
  description = "Project name. Used as the prefix for the bucket and table names."
  type        = string
  default     = "tier3"
}

variable "state_bucket_name" {
  description = <<-EOT
    Name of the state bucket. S3 bucket names are globally unique, so null
    derives one from the project, the account ID and the region, which cannot
    collide with another account's bucket.
  EOT
  type        = string
  default     = null
}

variable "lock_table_name" {
  description = "Name of the DynamoDB state lock table."
  type        = string
  default     = null
}

variable "noncurrent_version_expiration_days" {
  description = "Days before a superseded state version is deleted. Versioning is the undo button for a corrupted state file, and storing every version forever is the slow way to pay for it."
  type        = number
  default     = 90
}

variable "github_repository" {
  description = "GitHub repository allowed to assume the CI roles, as owner/name. This is the whole of the authorisation boundary for the OIDC trust, so it must not be widened to a wildcard."
  type        = string
  default     = "myu7769/tf-workspace"
}

variable "create_github_oidc_provider" {
  description = "Create the GitHub OIDC identity provider. Set to false if the account already has one, since AWS allows only a single provider per URL."
  type        = bool
  default     = true
}

variable "github_plan_role_name" {
  description = "Name of the role the pull request plan job and the drift job assume."
  type        = string
  default     = "github-actions-terraform-plan"
}

variable "create_apply_role" {
  description = <<-EOT
    Create a second, more privileged role for applying from CI.

    Off by default. A plan role only has to read, and read-only credentials
    reachable from a pull request branch are a much smaller problem than
    credentials that can create resources. Turn this on only once an
    environment protection rule gates the workflow that uses it.
  EOT
  type        = bool
  default     = false
}

variable "github_apply_role_name" {
  description = "Name of the apply role."
  type        = string
  default     = "github-actions-terraform-apply"
}

variable "apply_role_branches" {
  description = "Branches whose workflow runs may assume the apply role. Never widen this to a wildcard: any branch in the repository can run a workflow."
  type        = list(string)
  default     = ["main"]
}
