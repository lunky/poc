terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # Local state on purpose: this configuration creates the bucket that remote state lives in.
}

# The project's own account. Everything except one DNS record is created here.
provider "aws" {
  region              = var.region
  profile             = var.aws_profile
  allowed_account_ids = [var.aws_account_id] # refuse to run against any other account

  default_tags {
    tags = {
      Project     = var.project
      Environment = "shared"
      ManagedBy   = "terraform"
      Stack       = "infra/bootstrap"
    }
  }
}

# The account that owns the parent domain. Used only for the delegation record in dns.tf.
provider "aws" {
  alias               = "parent_dns"
  region              = var.region
  profile             = var.parent_dns_profile
  allowed_account_ids = [var.parent_dns_account_id]
}
