# Alerts live here rather than in infra/app so that they outlast pausing the site, the email
# subscription is only confirmed once, and the address never reaches GitHub.

# infra/app builds this topic's ARN from its name, so keep the two in step.
resource "aws_sns_topic" "alerts" {
  name = "${var.project}-alerts"
}

# AWS emails a link that must be clicked before any alert is delivered.
resource "aws_sns_topic_subscription" "alerts_email" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

# Covers the whole account, which holds only this project. It warns; it doesn't stop anything.
resource "aws_budgets_budget" "monthly" {
  name         = "${var.project}-monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.monthly_budget_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  notification {
    notification_type          = "ACTUAL"
    comparison_operator        = "GREATER_THAN"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    subscriber_email_addresses = [var.alert_email]
  }

  notification {
    notification_type          = "FORECASTED"
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    subscriber_email_addresses = [var.alert_email]
  }
}
