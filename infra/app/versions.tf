terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # The bucket name contains the account ID, so it is passed in:
  #   terraform init -backend-config="bucket=<state bucket>"
  backend "s3" {
    key          = "app/terraform.tfstate"
    region       = "ca-central-1"
    encrypt      = true
    use_lockfile = true
  }
}

# No profile here, because the pipeline runs this too. By hand, set AWS_PROFILE=xlsx-sum-dev.
provider "aws" {
  region              = var.region
  allowed_account_ids = [var.aws_account_id] # refuse to run against any other account

  default_tags {
    tags = {
      Project     = var.project
      Environment = var.environment
      ManagedBy   = "terraform"
      Stack       = "infra/app"
    }
  }
}
