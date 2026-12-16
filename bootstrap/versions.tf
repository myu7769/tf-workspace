terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.60"
    }
  }

  # Local state, on purpose.
  #
  # This configuration creates the S3 bucket and the DynamoDB table that every
  # other configuration uses as its backend. It cannot store its own state in a
  # bucket it has not created yet, so it keeps terraform.tfstate on disk.
  #
  # terraform.tfstate is gitignored. Back it up out of band, or re-import the
  # three or four resources it owns if it is ever lost: they are stable, rarely
  # change, and every one of them can be imported by name.
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project    = var.project
      Component  = "bootstrap"
      ManagedBy  = "terraform"
      Repository = "myu7769/tf-workspace"
      RootModule = "bootstrap"
    }
  }
}

data "aws_caller_identity" "current" {}

data "aws_region" "current" {}
