
data "aws_iam_instance_profile" "lab" {
  name = var.lab_instance_profile_name
}

resource "aws_sns_topic" "db_alerts" {
  name = "${var.project_name}-db-alerts"

  tags = { Name = "${var.project_name}-db-alerts" }
}

resource "aws_sns_topic_subscription" "db_alerts_email" {
  topic_arn = aws_sns_topic.db_alerts.arn
  protocol  = "email"
  endpoint  = var.db_alert_email
}

# alarme dispara de ficar 2 vezes seguidas por mais de 300s acima de 90%.
resource "aws_cloudwatch_metric_alarm" "db_disk_used" {
  alarm_name          = "${var.project_name}-db-armazenamento-90pct"
  alarm_description   = "Uso do volume de dados do MySQL (/var/lib/mysql) na instancia db atingiu 90%"
  namespace           = "CWAgent"
  metric_name         = "disk_used_percent"
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 2
  threshold           = var.db_alert_threshold_percent
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "missing"

  dimensions = {
    InstanceId = aws_instance.db.id
    path       = "/var/lib/mysql"
    fstype     = "ext4"
  }

  alarm_actions = [aws_sns_topic.db_alerts.arn]
  ok_actions    = [aws_sns_topic.db_alerts.arn]

  tags = { Name = "${var.project_name}-db-armazenamento-90pct" }
}
