# Remote state storage.
#
# Order matters: this configuration has to be applied before any environment
# can run `terraform init` against the S3 backend. See the README.

locals {
  account_id = data.aws_caller_identity.current.account_id

  state_bucket_name = coalesce(
    var.state_bucket_name,
    "${var.project}-tfstate-${local.account_id}-${data.aws_region.current.name}"
  )

  lock_table_name = coalesce(var.lock_table_name, "${var.project}-tflock")
}

resource "aws_s3_bucket" "state" {
  # checkov:skip=CKV_AWS_145: SSE-S3 rather than a customer-managed KMS key, for cost. See the encryption resource below for the full reasoning.
  # checkov:skip=CKV_AWS_18: no access logging. It needs a second bucket billed per GB, and CloudTrail data events answer "who read the state" better.
  # checkov:skip=CKV_AWS_144: no cross-region replication. Versioning already makes state recoverable, and replication doubles storage cost to guard against a region loss that would also have taken the infrastructure the state describes.
  # checkov:skip=CKV2_AWS_62: no event notifications. Nothing consumes them.
  bucket = local.state_bucket_name

  # State files are the one thing in the account that must not be deleted by
  # accident. Removing this needs a deliberate edit, which is the point.
  lifecycle {
    prevent_destroy = true
  }

  tags = {
    Name = local.state_bucket_name
  }
}

# Versioning is what makes a corrupted or truncated state file recoverable: the
# previous version is still there and can be promoted back.
resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id

  versioning_configuration {
    status = "Enabled"
  }
}

# Server-side encryption with SSE-S3 (AES256).
#
# A customer-managed KMS key would give per-key access control and an audit
# trail of every decrypt, which is the better answer for a shared account. It
# is not the default here because a KMS key is billed at about USD 1 per month
# plus request charges, and this repository targets a new free-tier account
# where that is a visible fraction of the bill. Swap sse_algorithm for
# "aws:kms" and set kms_master_key_id to move up.
#
resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }

    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket = aws_s3_bucket.state.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# Every state write creates a new version. Without this rule the bucket grows
# without bound.
resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    id     = "expire-noncurrent-state-versions"
    status = "Enabled"

    filter {}

    noncurrent_version_expiration {
      noncurrent_days = var.noncurrent_version_expiration_days
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }

  depends_on = [aws_s3_bucket_versioning.state]
}

data "aws_iam_policy_document" "state_bucket" {
  # Reject anything that is not TLS. State files contain resource identifiers,
  # and for some providers secrets, in cleartext.
  statement {
    sid    = "DenyInsecureTransport"
    effect = "Deny"

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    actions = ["s3:*"]

    resources = [
      aws_s3_bucket.state.arn,
      "${aws_s3_bucket.state.arn}/*",
    ]

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "state" {
  bucket = aws_s3_bucket.state.id
  policy = data.aws_iam_policy_document.state_bucket.json

  depends_on = [aws_s3_bucket_public_access_block.state]
}

# State locking.
#
# Two applies running at once against the same state produce a state file that
# describes neither of them. The lock table is how the S3 backend stops that.
#
# Terraform 1.10 added native S3 locking via `use_lockfile`, which makes this
# table optional. The table is kept because it is still the widely supported
# mechanism, it works with every Terraform version a reviewer is likely to
# have, and on-demand billing for a table that sees a few writes a day costs
# effectively nothing.
resource "aws_dynamodb_table" "lock" {
  # checkov:skip=CKV_AWS_119: encryption is on with the AWS-owned key. A customer-managed key costs about USD 1 per month and the table holds a lock digest, not data.
  name         = local.lock_table_name
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "LockID"

  attribute {
    name = "LockID"
    type = "S"
  }

  # A lost lock table means every subsequent apply has to be forced with
  # -lock=false, which removes the protection entirely.
  point_in_time_recovery {
    enabled = true
  }

  server_side_encryption {
    enabled = true
  }

  lifecycle {
    prevent_destroy = true
  }

  tags = {
    Name = local.lock_table_name
  }
}
