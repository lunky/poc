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

variable "domain_name" {
  description = "Address of the app, for example app.example.com. Set it in terraform.tfvars."
  type        = string
}

variable "parent_domain" {
  description = "Existing Route 53 domain that domain_name sits under, for example example.com."
  type        = string
}

variable "parent_dns_account_id" {
  description = "AWS account that holds the parent domain's hosted zone."
  type        = string
}

variable "parent_dns_profile" {
  description = "Local AWS CLI profile for the parent domain's account."
  type        = string
  default     = "default"
}

variable "alert_email" {
  description = "Receives budget alerts and the site-down alarm. Set it in terraform.tfvars; never commit it."
  type        = string
}

variable "monthly_budget_usd" {
  description = "Monthly cost to warn about, for the whole account."
  type        = number
  default     = 75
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
    Start of the OIDC "sub" claim for the GitHub repo, including GitHub's immutable owner and repo IDs:
    repo:<owner>@<owner id>/<repo>@<repo id>. No default, so a copy of this template can't trust the wrong repo.
    scripts/new-project.sh tfvars looks it up.
  EOT
  type        = string

  validation {
    condition     = can(regex("^repo:[^@/]+@[0-9]+/[^@/]+@[0-9]+$", var.github_subject_prefix))
    error_message = "Must look like repo:owner@123/name@456."
  }
}
