# Partial backend configuration.
#
# The bucket name and the lock table are deliberately not hardcoded here. They
# are created by the bootstrap configuration, which has to run first, and the
# bucket name has to be globally unique so it cannot be committed as a literal
# that works in every account.
#
# Supply the values at init time:
#
#   terraform init -backend-config=backend.hcl
#
# Copy backend.hcl.example to backend.hcl and fill it in. backend.hcl is
# gitignored because it names a real bucket in a real account.
#
# CI passes the same values from repository variables, so nothing secret is
# needed to read the state configuration.
terraform {
  backend "s3" {}
}
