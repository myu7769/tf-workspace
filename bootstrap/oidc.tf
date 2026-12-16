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

    # Scoped to the environment state keys. The bootstrap state is not in
    # this bucket at all, and nothing else should be, but a prefix condition
    # means a future object in the bucket is not readable by anyone who can
    # open a pull request.
    resources = [
      aws_s3_bucket.state.arn,
      "${aws_s3_bucket.state.arn}/envs/*",
    ]
  }

  # A plan takes the state lock for the duration of the refresh, so it needs
  # write access to the lock table even though it never writes state. The
  # LeadingKeys condition restricts that to the lock items of the environment
  # state keys, so the role cannot delete an unrelated lock and let two
  # applies run against the same state.
  statement {
    sid    = "TakeStateLock"
    effect = "Allow"

    actions = [
      "dynamodb:DeleteItem",
      "dynamodb:GetItem",
      "dynamodb:PutItem",
    ]

    resources = [aws_dynamodb_table.lock.arn]

    condition {
      test     = "ForAllValues:StringLike"
      variable = "dynamodb:LeadingKeys"
      values   = ["${aws_s3_bucket.state.id}/envs/*"]
    }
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
# A role that may create a role and write an inline policy on it can grant
# itself anything, then pass that role to EC2 and read the credentials off the
# instance. Scoping the resource ARNs to the project prefix does not close
# that: the caller controls the names. Two conditions do close it.
#
#   1. Every role this role creates must carry the permissions boundary below,
#      and the boundary cannot be removed or replaced. A boundary is a ceiling:
#      the role's effective permissions are the intersection of its policies
#      and the boundary, so an inline policy granting "*" still yields only
#      what the boundary allows, and the boundary allows no IAM write at all.
#   2. iam:AttachRolePolicy is restricted to an explicit list of AWS-managed
#      policy ARNs. Without the iam:PolicyARN condition the role could attach
#      AdministratorAccess to a role it created.
resource "aws_iam_policy" "workload_boundary" {
  count = var.create_apply_role ? 1 : 0

  name        = "${var.project}-workload-boundary"
  description = "Ceiling for every workload role created by CI. Grants no IAM write and no ability to assume another role."
  policy      = data.aws_iam_policy_document.workload_boundary[0].json

  tags = {
    Name = "${var.project}-workload-boundary"
  }
}

data "aws_iam_policy_document" "workload_boundary" {
  count = var.create_apply_role ? 1 : 0

  # The services a workload role in this stack legitimately talks to. Read as
  # a ceiling, not as a grant: a role still needs its own policy to do any of
  # this.
  statement {
    sid    = "WorkloadServiceCeiling"
    effect = "Allow"

    actions = [
      "cloudwatch:PutMetricData",
      "ec2messages:*",
      "logs:CreateLogStream",
      "logs:DescribeLogStreams",
      "logs:PutLogEvents",
      "s3:GetObject",
      "ssm:*",
      "ssmmessages:*",
    ]

    resources = ["*"]
  }

  # Named explicitly so that the ceiling cannot be read as permitting IAM
  # writes or lateral movement even if a future statement is added above.
  statement {
    sid    = "NeverIamWritesOrAssumeRole"
    effect = "Deny"

    actions = [
      "iam:*",
      "organizations:*",
      "sts:AssumeRole",
    ]

    resources = ["*"]
  }
}

data "aws_iam_policy_document" "apply_iam" {
  count = var.create_apply_role ? 1 : 0

  # Creating a role, and writing policy on to it, only with the boundary
  # attached.
  statement {
    sid    = "ManageProjectRolesUnderBoundary"
    effect = "Allow"

    actions = [
      "iam:CreateRole",
      "iam:DeleteRolePolicy",
      "iam:PutRolePolicy",
      "iam:UpdateRole",
    ]

    resources = [
      "arn:aws:iam::${local.account_id}:role/${var.project}-*",
    ]

    condition {
      test     = "StringEquals"
      variable = "iam:PermissionsBoundary"
      values   = [aws_iam_policy.workload_boundary[0].arn]
    }
  }

  # Attaching a managed policy, only the two this stack actually uses, and
  # only to a role that carries the boundary.
  statement {
    sid    = "AttachOnlyTheseManagedPolicies"
    effect = "Allow"

    actions = [
      "iam:AttachRolePolicy",
      "iam:DetachRolePolicy",
    ]

    resources = [
      "arn:aws:iam::${local.account_id}:role/${var.project}-*",
    ]

    condition {
      test     = "ArnEquals"
      variable = "iam:PolicyARN"
      values = [
        "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore",
        "arn:aws:iam::aws:policy/service-role/AmazonRDSEnhancedMonitoringRole",
      ]
    }

    condition {
      test     = "StringEquals"
      variable = "iam:PermissionsBoundary"
      values   = [aws_iam_policy.workload_boundary[0].arn]
    }
  }

  # Operations that cannot raise privilege: deleting, tagging, and the
  # instance profile plumbing.
  statement {
    sid    = "ManageProjectRoleLifecycle"
    effect = "Allow"

    actions = [
      "iam:AddRoleToInstanceProfile",
      "iam:CreateInstanceProfile",
      "iam:DeleteInstanceProfile",
      "iam:DeleteRole",
      "iam:RemoveRoleFromInstanceProfile",
      "iam:TagInstanceProfile",
      "iam:TagRole",
      "iam:UntagRole",
    ]

    resources = [
      "arn:aws:iam::${local.account_id}:role/${var.project}-*",
      "arn:aws:iam::${local.account_id}:instance-profile/${var.project}-*",
    ]
  }

  # The boundary is only a ceiling for as long as it cannot be taken off, and
  # the role must not be able to rewrite the boundary policy itself.
  statement {
    sid    = "NeverEscapeTheBoundary"
    effect = "Deny"

    actions = [
      "iam:CreatePolicyVersion",
      "iam:DeleteRolePermissionsBoundary",
      "iam:DeletePolicy",
      "iam:DeletePolicyVersion",
      "iam:SetDefaultPolicyVersion",
    ]

    resources = [aws_iam_policy.workload_boundary[0].arn]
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
        "monitoring.rds.amazonaws.com",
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
      "${aws_s3_bucket.state.arn}/envs/*",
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

    condition {
      test     = "ForAllValues:StringLike"
      variable = "dynamodb:LeadingKeys"
      values   = ["${aws_s3_bucket.state.id}/envs/*"]
    }
  }
}

resource "aws_iam_role_policy" "apply_iam" {
  count = var.create_apply_role ? 1 : 0

  name   = "terraform-apply-iam"
  role   = aws_iam_role.apply[0].id
  policy = data.aws_iam_policy_document.apply_iam[0].json
}
