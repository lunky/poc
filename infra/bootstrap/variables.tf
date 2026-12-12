variable "aws_account_id" {
  description = "The only AWS account this configuration may be applied to. Set it in terraform.tfvars."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.aws_account_id))
    error_message = "Must be a 12-digit AWS account ID."
  }
}

variable "aws_profile" {
  description = "Local AWS CLI profile to use."
  type        = string
  default     = "xlsx-sum-dev"
}

variable "region" {
  type    = string
  default = "ca-central-1"
}

variable "project" {
  type    = string
  default = "xlsx-sum"
}

variable "github_subject_prefix" {
  description = <<-EOT
    Start of the OIDC "sub" claim for the GitHub repo, including GitHub's immutable owner and repo IDs.
    Look it up with: gh api repos/lunky/poc/actions/oidc/customization/sub
  EOT
  type        = string
  default     = "repo:lunky@1747884/poc@1494070049"
}
