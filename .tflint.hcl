# tflint catches what `terraform validate` cannot: a provider argument that is
# valid HCL but an invalid value, a deprecated syntax, a declaration nothing
# uses.

config {
  call_module_type = "local"
}

plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

plugin "aws" {
  enabled = true
  version = "0.32.0"
  source  = "github.com/terraform-linters/tflint-ruleset-aws"
}
