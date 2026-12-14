variable "aws_account_id" {
  description = "The only AWS account this configuration may be applied to."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.aws_account_id))
    error_message = "Must be a 12-digit AWS account ID."
  }
}

variable "domain_name" {
  description = "Address of the app. Its hosted zone is created by infra/bootstrap."
  type        = string
}

variable "image_tag" {
  description = "Container image tag to deploy: the full git commit SHA."
  type        = string
}

variable "region" {
  type    = string
  default = "ca-central-1"
}

variable "project" {
  type    = string
  default = "xlsx-sum"
}

variable "environment" {
  type    = string
  default = "dev"
}

locals {
  # The pipeline's apply role may only manage IAM roles, log groups and alarms that start with this name.
  name     = "${var.project}-${var.environment}"
  app_port = 8080
}
