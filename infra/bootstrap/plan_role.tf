# Assumed by pull request workflows to run `terraform plan`.
resource "aws_iam_role" "plan" {
  name               = "${var.project}-plan"
  description        = "GitHub Actions: terraform plan on pull requests"
  assume_role_policy = data.aws_iam_policy_document.github_trust["plan"].json
}

# Broader than production should be: reads everything in the account, including the state bucket.
resource "aws_iam_role_policy_attachment" "plan_read_only" {
  role       = aws_iam_role.plan.name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

data "aws_iam_policy_document" "plan" {
  statement {
    sid       = "StateLock"
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = [local.state_lock_arn]
  }

  # ReadOnlyAccess would let any pull request workflow read the app's credentials. This covers all
  # parameters because access to a parent path overrides a deny on the paths below it.
  statement {
    sid       = "NoParameterValues"
    effect    = "Deny"
    actions   = ["ssm:GetParameter*"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "plan" {
  name   = "terraform-plan"
  role   = aws_iam_role.plan.id
  policy = data.aws_iam_policy_document.plan.json
}
