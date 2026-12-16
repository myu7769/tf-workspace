terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.60"
    }
  }
}

provider "aws" {
  region = var.region

  # Every resource in the account carries these, so cost allocation by tag and
  # "what is this and who owns it" both work without touching each module.
  default_tags {
    tags = {
      Project     = var.project
      Environment = var.environment
      ManagedBy   = "terraform"
      Repository  = "myu7769/tf-workspace"
      RootModule  = "envs/prod"
    }
  }
}
