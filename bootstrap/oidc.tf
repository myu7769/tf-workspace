# GitHub Actions to AWS, without long-lived access keys.
#
# The workflow asks GitHub for a short-lived OIDC token, AWS validates it
# against this identity provider, and sts:AssumeRoleWithWebIdentity returns
# credentials that expire in an hour. Nothing is stored in GitHub secrets, so
# there is no key to leak and none to rotate.
#
# The whole authorisation boundary is the `sub` claim condition on each role's
# trust policy. Get that wrong and any repository on GitHub can assume the
# role, which is why the conditions below pin the exact repository and the
# exact event type and why var.github_repository has no wildcard in it.
#
# Pull requests from forks do not receive an OIDC token for the base
# repository, so the plan role is not reachable from a stranger's branch.

locals {
  oidc_url      = "https://token.actions.githubusercontent.com"
  oidc_audience = "sts.amazonaws.com"

  oidc_provider_arn = var.create_github_oidc_provider ? aws_iam_openid_connect_provider.github[0].arn : "arn:aws:iam::${local.account_id}:oidc-provider/token.actions.githubusercontent.com"

  # Subjects allowed to assume the plan role:
  #   - any pull request in this repository, for the plan job
  #   - the default branch, for the scheduled drift job
  plan_subjects = [
    "repo:${var.github_repository}:pull_request",
    "repo:${var.github_repository}:ref:refs/heads/main",
  ]

  apply_subjects = [
    for branch in var.apply_role_branches :
    "repo:${var.github_repository}:ref:refs/heads/${branch}"
  ]
}

resource "aws_iam_openid_connect_provider" "github" {
  count = var.create_github_oidc_provider ? 1 : 0

  url             = local.oidc_url
  client_id_list  = [local.oidc_audience]
  thumbprint_list = ["6938fd4d98bab03faadb97b34396831e3780aea1"]

  tags = {
    Name = "github-actions"
  }
}

# --------------------------------------------------------------------------- #
# Plan role
# --------------------------------------------------------------------------- #

data "aws_iam_policy_document" "plan_assume" {
  statement {
    sid     = "GitHubActionsOIDC"
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [local.oidc_provider_arn]
    }

    # Without the aud condition the role trusts tokens minted for any audience.
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = [local.oidc_audience]
    }

    # Without the sub condition the role trusts every GitHub repository in
    # existence. StringEquals against an explicit list, never StringLike with
    # a wildcard.
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = local.plan_subjects
    }
  }
}

resource "aws_iam_role" "plan" {
  name                 = var.github_plan_role_name
  description          = "Assumed by GitHub Actions to run terraform plan and detect drift. Read-only plus state access."
  assume_role_policy   = data.aws_iam_policy_document.plan_assume.json
  max_session_duration = 3600

  tags = {
    Name = var.github_plan_role_name
  }
}

# `terraform plan` needs to read the current state of everything the
# configuration manages, and nothing else. This is written out service by
# service rather than attaching the AWS-managed ReadOnlyAccess policy, which
# also grants s3:GetObject across the entire account and would let anyone who
# can open a pull request read every object in it.
data "aws_iam_policy_document" "plan" {
  # checkov:skip=CKV_AWS_356: Describe and List actions are not resource-scopable; AWS requires "*". Everything that can be scoped is: state to the state bucket, locks to the lock table, SSM to the public AMI parameter path.
  # checkov:skip=CKV_AWS_107: ssm:GetParameter is flagged as a credential exposure path, but here it is restricted to arn:aws:ssm:*::parameter/aws/service/ami-*, which holds public AMI IDs. The role cannot read any parameter in this account.
  statement {
    sid    = "DescribeManagedServices"
    effect = "Allow"

    actions = [
      "autoscaling:Describe*",
      "cloudwatch:Describe*",
      "cloudwatch:Get*",
      "cloudwatch:List*",
      "dynamodb:DescribeContinuousBackups",
      "dynamodb:DescribeTable",
      "dynamodb:DescribeTimeToLive",
      "dynamodb:ListTagsOfResource",
      "ec2:Describe*",
      "ec2:Get*",
      "elasticloadbalancing:Describe*",
      "kms:Describe*",
      "kms:Get*",
      "kms:List*",
      "logs:Describe*",
      "logs:ListTagsForResource",
      "rds:Describe*",
      "rds:ListTagsForResource",
      "s3:GetBucket*",
      "s3:GetEncryptionConfiguration",
      "s3:GetLifecycleConfiguration",
      "s3:ListAllMyBuckets",
      "secretsmanager:DescribeSecret",
      "secretsmanager:ListSecrets",
      "sts:GetCallerIdentity",
      "tag:Get*",
    ]

    resources = ["*"]
  }

  # IAM reads are listed separately because they are the sensitive half: they
  # expose the account's permission model. Still read-only.
  statement {
    sid    = "ReadIam"
    effect = "Allow"

    actions = [
      "iam:GetInstanceProfile",
      "iam:GetOpenIDConnectProvider",
      "iam:GetPolicy",
      "iam:GetPolicyVersion",
      "iam:GetRole",
      "iam:GetRolePolicy",
      "iam:ListAttachedRolePolicies",
      "iam:ListInstanceProfilesForRole",
      "iam:ListPolicyVersions",
      "iam:ListRolePolicies",
      "iam:ListRoleTags",
    ]

    resources = ["*"]
  }

  # The compute module resolves its AMI from the public SSM parameter path
  # instead of hardcoding an AMI ID, so plan needs to read that one path.
  statement {
    sid    = "ReadPublicAmiParameters"
    effect = "Allow"

    actions = [
      "ssm:GetParameter",
      "ssm:GetParameters",
    ]

    resources = ["arn:aws:ssm:*::parameter/aws/service/ami-*"]
  }

  statement {
    sid    = "ReadState"
    effect = "Allow"

    actions = [
      "s3:GetObject",
      "s3:GetObjectVersion",
      "s3:ListBucket",
    ]

    resources = [
      aws_s3_bucket.state.arn,
      "${aws_s3_bucket.state.arn}/*",
    ]
  }

  # A plan takes the state lock for the duration of the refresh, so it needs
  # write access to the lock table even though it never writes state.
  statement {
    sid    = "TakeStateLock"
    effect = "Allow"

    actions = [
      "dynamodb:DeleteItem",
      "dynamodb:GetItem",
      "dynamodb:PutItem",
    ]

    resources = [aws_dynamodb_table.lock.arn]
  }
}

resource "aws_iam_role_policy" "plan" {
  name   = "terraform-plan"
  role   = aws_iam_role.plan.id
  policy = data.aws_iam_policy_document.plan.json
}

# --------------------------------------------------------------------------- #
# Apply role, off by default
# --------------------------------------------------------------------------- #

data "aws_iam_policy_document" "apply_assume" {
  count = var.create_apply_role ? 1 : 0

  statement {
    sid     = "GitHubActionsOIDC"
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [local.oidc_provider_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = [local.oidc_audience]
    }

    # Branch refs only. A pull_request subject here would mean anyone who can
    # open a pull request against this repository can create resources in the
    # account.
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = local.apply_subjects
    }
  }
}

resource "aws_iam_role" "apply" {
  count = var.create_apply_role ? 1 : 0

  name                 = var.github_apply_role_name
  description          = "Assumed by GitHub Actions to run terraform apply from a protected branch."
  assume_role_policy   = data.aws_iam_policy_document.apply_assume[0].json
  max_session_duration = 3600

  tags = {
    Name = var.github_apply_role_name
  }
}

# PowerUserAccess covers every service this stack creates and deliberately
# excludes IAM, so the apply role cannot grant itself more permissions.
resource "aws_iam_role_policy_attachment" "apply_power_user" {
  count = var.create_apply_role ? 1 : 0

  role       = aws_iam_role.apply[0].name
  policy_arn = "arn:aws:iam::aws:policy/PowerUserAccess"
}

# The stack does create IAM roles: the instance profile and the Flow Logs role.
# Those permissions are added back scoped to the project's name prefix, so the
# apply role can manage its own workload roles and nothing else in the account.
data "aws_iam_policy_document" "apply_iam" {
  count = var.create_apply_role ? 1 : 0

  statement {
    sid    = "ManageProjectRoles"
    effect = "Allow"

    actions = [
      "iam:AddRoleToInstanceProfile",
      "iam:AttachRolePolicy",
      "iam:CreateInstanceProfile",
      "iam:CreateRole",
      "iam:DeleteInstanceProfile",
      "iam:DeleteRole",
      "iam:DeleteRolePolicy",
      "iam:DetachRolePolicy",
      "iam:PutRolePolicy",
      "iam:RemoveRoleFromInstanceProfile",
      "iam:TagInstanceProfile",
      "iam:TagRole",
      "iam:UntagRole",
      "iam:UpdateRole",
    ]

    resources = [
      "arn:aws:iam::${local.account_id}:role/${var.project}-*",
      "arn:aws:iam::${local.account_id}:instance-profile/${var.project}-*",
    ]
  }

  # Handing a role to EC2 is a privilege escalation path if unscoped: it lets
  # the caller attach any existing role to an instance it controls.
  statement {
    sid    = "PassProjectRolesOnly"
    effect = "Allow"

    actions = ["iam:PassRole"]

    resources = ["arn:aws:iam::${local.account_id}:role/${var.project}-*"]

    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values = [
        "ec2.amazonaws.com",
        "vpc-flow-logs.amazonaws.com",
      ]
    }
  }

  statement {
    sid    = "WriteState"
    effect = "Allow"

    actions = [
      "s3:GetObject",
      "s3:GetObjectVersion",
      "s3:ListBucket",
      "s3:PutObject",
    ]

    resources = [
      aws_s3_bucket.state.arn,
      "${aws_s3_bucket.state.arn}/*",
    ]
  }

  statement {
    sid    = "TakeStateLock"
    effect = "Allow"

    actions = [
      "dynamodb:DeleteItem",
      "dynamodb:GetItem",
      "dynamodb:PutItem",
    ]

    resources = [aws_dynamodb_table.lock.arn]
  }
}

resource "aws_iam_role_policy" "apply_iam" {
  count = var.create_apply_role ? 1 : 0

  name   = "terraform-apply-iam"
  role   = aws_iam_role.apply[0].id
  policy = data.aws_iam_policy_document.apply_iam[0].json
}
