locals {
  alarm_actions = var.enable_alarms ? [aws_sns_topic.alerts.arn] : []
}

resource "aws_cloudwatch_metric_alarm" "cost_spike_warning" {
  count = var.enable_alarms ? 1 : 0

  alarm_name          = "${local.name_prefix}-cost-spike-warning"
  alarm_description   = "Estimated Bedrock spend is above the warning spike ratio threshold"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  datapoints_to_alarm = 2
  threshold           = var.warning_spike_ratio_threshold
  treat_missing_data  = "notBreaching"

  namespace   = var.metric_namespace
  metric_name = "CostSpikeRatio"
  period      = 300
  statistic   = "Average"

  dimensions = {
    Environment = var.environment
  }

  alarm_actions = local.alarm_actions
  ok_actions    = local.alarm_actions
}

resource "aws_cloudwatch_metric_alarm" "cost_spike_critical" {
  count = var.enable_alarms ? 1 : 0

  alarm_name          = "${local.name_prefix}-cost-spike-critical"
  alarm_description   = "Estimated Bedrock spend is above the critical spike ratio threshold"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  datapoints_to_alarm = 1
  threshold           = var.critical_spike_ratio_threshold
  treat_missing_data  = "notBreaching"

  namespace   = var.metric_namespace
  metric_name = "CostSpikeRatio"
  period      = 300
  statistic   = "Average"

  dimensions = {
    Environment = var.environment
  }

  alarm_actions = local.alarm_actions
  ok_actions    = local.alarm_actions
}

resource "aws_cloudwatch_metric_alarm" "projected_daily_budget" {
  count = var.enable_alarms ? 1 : 0

  alarm_name          = "${local.name_prefix}-projected-daily-budget"
  alarm_description   = "Projected daily Bedrock spend is above the configured budget"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  datapoints_to_alarm = 2
  threshold           = var.daily_budget_usd
  treat_missing_data  = "notBreaching"

  namespace   = var.metric_namespace
  metric_name = "ProjectedDailySpendUSD"
  period      = 300
  statistic   = "Average"

  dimensions = {
    Environment = var.environment
  }

  alarm_actions = local.alarm_actions
  ok_actions    = local.alarm_actions
}

resource "aws_cloudwatch_metric_alarm" "parser_errors" {
  count = var.enable_alarms ? 1 : 0

  alarm_name          = "${local.name_prefix}-parser-errors"
  alarm_description   = "Parser Lambda is failing to process Bedrock invocation logs"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  threshold           = 0
  treat_missing_data  = "notBreaching"

  namespace   = var.metric_namespace
  metric_name = "ParserErrorCount"
  period      = 300
  statistic   = "Sum"

  dimensions = {
    Environment = var.environment
  }

  alarm_actions = local.alarm_actions
  ok_actions    = local.alarm_actions
}

resource "aws_cloudwatch_metric_alarm" "pricing_lookup_misses" {
  count = var.enable_alarms ? 1 : 0

  alarm_name          = "${local.name_prefix}-pricing-lookup-misses"
  alarm_description   = "Parser could not find pricing for one or more Bedrock model invocations"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  threshold           = 0
  treat_missing_data  = "notBreaching"

  namespace   = var.metric_namespace
  metric_name = "PricingLookupMissCount"
  period      = 300
  statistic   = "Sum"

  dimensions = {
    Environment = var.environment
  }

  alarm_actions = local.alarm_actions
  ok_actions    = local.alarm_actions
}

resource "aws_cloudwatch_metric_alarm" "lambda_parser_errors" {
  count = var.enable_alarms ? 1 : 0

  alarm_name          = "${local.name_prefix}-lambda-parser-errors"
  alarm_description   = "AWS Lambda reported parser invocation errors"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  threshold           = 0
  treat_missing_data  = "notBreaching"

  namespace   = "AWS/Lambda"
  metric_name = "Errors"
  period      = 300
  statistic   = "Sum"

  dimensions = {
    FunctionName = aws_lambda_function.parser.function_name
  }

  alarm_actions = local.alarm_actions
  ok_actions    = local.alarm_actions
}

resource "aws_cloudwatch_metric_alarm" "lambda_parser_throttles" {
  count = var.enable_alarms ? 1 : 0

  alarm_name          = "${local.name_prefix}-lambda-parser-throttles"
  alarm_description   = "AWS Lambda throttled parser invocations"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  threshold           = 0
  treat_missing_data  = "notBreaching"

  namespace   = "AWS/Lambda"
  metric_name = "Throttles"
  period      = 300
  statistic   = "Sum"

  dimensions = {
    FunctionName = aws_lambda_function.parser.function_name
  }

  alarm_actions = local.alarm_actions
  ok_actions    = local.alarm_actions
}

resource "aws_cloudwatch_metric_alarm" "subscription_delivery_errors" {
  count = var.enable_alarms ? 1 : 0

  alarm_name          = "${local.name_prefix}-subscription-delivery-errors"
  alarm_description   = "CloudWatch Logs received errors while forwarding Bedrock logs to the parser subscription destination"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  threshold           = 0
  treat_missing_data  = "notBreaching"

  namespace   = "AWS/Logs"
  metric_name = "DeliveryErrors"
  period      = 300
  statistic   = "Sum"

  dimensions = {
    LogGroupName    = aws_cloudwatch_log_group.bedrock_invocations.name
    DestinationType = "Lambda"
    FilterName      = local.bedrock_subscription_filter_name
  }

  alarm_actions = local.alarm_actions
  ok_actions    = local.alarm_actions
}

resource "aws_cloudwatch_metric_alarm" "subscription_delivery_throttling" {
  count = var.enable_alarms ? 1 : 0

  alarm_name          = "${local.name_prefix}-subscription-delivery-throttling"
  alarm_description   = "CloudWatch Logs was throttled while forwarding Bedrock logs to the parser subscription destination"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  threshold           = 0
  treat_missing_data  = "notBreaching"

  namespace   = "AWS/Logs"
  metric_name = "DeliveryThrottling"
  period      = 300
  statistic   = "Sum"

  dimensions = {
    LogGroupName    = aws_cloudwatch_log_group.bedrock_invocations.name
    DestinationType = "Lambda"
    FilterName      = local.bedrock_subscription_filter_name
  }

  alarm_actions = local.alarm_actions
  ok_actions    = local.alarm_actions
}
