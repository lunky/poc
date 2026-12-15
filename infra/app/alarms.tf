locals {
  # Created by infra/bootstrap. Built from its name, so this configuration needs no access to it.
  alerts_topic_arn = "arn:aws:sns:${var.region}:${var.aws_account_id}:${var.project}-alerts"
}

# "The site is down": no healthy task for three minutes. It can't see DNS or certificate problems,
# because it looks from inside the load balancer.
resource "aws_cloudwatch_metric_alarm" "site_down" {
  alarm_name        = "${local.name}-site-down"
  alarm_description = "No healthy ${local.name} task behind the load balancer for 3 minutes."

  namespace           = "AWS/ApplicationELB"
  metric_name         = "HealthyHostCount"
  statistic           = "Maximum"
  comparison_operator = "LessThanThreshold"
  threshold           = 1
  period              = 60
  evaluation_periods  = 3

  # With no tasks registered at all, the metric stops being reported.
  treat_missing_data = "breaching"

  dimensions = {
    LoadBalancer = aws_lb.main.arn_suffix
    TargetGroup  = aws_lb_target_group.app.arn_suffix
  }

  alarm_actions = [local.alerts_topic_arn]
  ok_actions    = [local.alerts_topic_arn]

  # Still goes off for about two minutes when the stack is first created: the metric has no history yet,
  # and missing data counts as down.
  depends_on = [aws_ecs_service.app]
}
