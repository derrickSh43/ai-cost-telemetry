resource "aws_cloudwatch_dashboard" "bedrock_cost" {
  count = var.enable_dashboard ? 1 : 0

  dashboard_name = local.dashboard_name

  dashboard_body = jsonencode({
    widgets = [
      {
        type   = "metric"
        x      = 0
        y      = 0
        width  = 12
        height = 6
        properties = {
          title   = "5-minute spend vs MA20"
          region  = var.aws_region
          view    = "timeSeries"
          stacked = false
          metrics = [
            [var.metric_namespace, "EstimatedCostUSD", "Environment", var.environment, { id = "m1", label = "5-minute estimated spend", period = 300, stat = "Sum" }],
            [var.metric_namespace, "EstimatedCostMA20USD", "Environment", var.environment, { id = "m2", label = "MA20", period = 300, stat = "Average" }]
          ]
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 0
        width  = 12
        height = 6
        properties = {
          title  = "Spike ratio and projected daily spend"
          region = var.aws_region
          view   = "timeSeries"
          metrics = [
            [var.metric_namespace, "CostSpikeRatio", "Environment", var.environment, { id = "m1", label = "spike ratio", period = 300, stat = "Average", yAxis = "left" }],
            [var.metric_namespace, "ProjectedDailySpendUSD", "Environment", var.environment, { id = "m2", label = "projected daily USD", period = 300, stat = "Average", yAxis = "right" }]
          ]
        }
      },
      {
        type   = "metric"
        x      = 0
        y      = 6
        width  = 12
        height = 6
        properties = {
          title  = "Token usage"
          region = var.aws_region
          view   = "timeSeries"
          metrics = [
            [var.metric_namespace, "InputTokens", "Environment", var.environment, { id = "m1", label = "input tokens", period = 300, stat = "Sum" }],
            [var.metric_namespace, "OutputTokens", "Environment", var.environment, { id = "m2", label = "output tokens", period = 300, stat = "Sum" }],
            [var.metric_namespace, "CacheReadTokens", "Environment", var.environment, { id = "m3", label = "cache read tokens", period = 300, stat = "Sum" }],
            [var.metric_namespace, "CacheWriteTokens", "Environment", var.environment, { id = "m4", label = "cache write tokens", period = 300, stat = "Sum" }]
          ]
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 6
        width  = 12
        height = 6
        properties = {
          title  = "Invocation count"
          region = var.aws_region
          view   = "timeSeries"
          metrics = [
            [var.metric_namespace, "InvocationCount", "Environment", var.environment, { id = "m1", label = "invocations", period = 300, stat = "Sum" }]
          ]
        }
      },
      {
        type   = "metric"
        x      = 0
        y      = 12
        width  = 12
        height = 6
        properties = {
          title  = "Top models by estimated spend"
          region = var.aws_region
          view   = "timeSeries"
          metrics = [
            [{ expression = "SORT(SEARCH('{${var.metric_namespace},Environment,ModelId} MetricName=\"EstimatedCostUSD\" Environment=\"${var.environment}\"', 'Sum', 300), SUM, DESC, 10)", id = "e1", label = "top models" }]
          ]
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 12
        width  = 12
        height = 6
        properties = {
          title  = "Top workflows by estimated spend"
          region = var.aws_region
          view   = "timeSeries"
          metrics = [
            [{ expression = "SORT(SEARCH('{${var.metric_namespace},Environment,WorkflowId} MetricName=\"EstimatedCostUSD\" Environment=\"${var.environment}\"', 'Sum', 300), SUM, DESC, 10)", id = "e1", label = "top workflows" }]
          ]
        }
      },
      {
        type   = "metric"
        x      = 0
        y      = 18
        width  = 12
        height = 6
        properties = {
          title  = "Parser health"
          region = var.aws_region
          view   = "timeSeries"
          metrics = [
            [var.metric_namespace, "ParserErrorCount", "Environment", var.environment, { id = "m1", label = "parser errors", period = 300, stat = "Sum" }],
            [var.metric_namespace, "PricingLookupMissCount", "Environment", var.environment, { id = "m2", label = "pricing lookup misses", period = 300, stat = "Sum" }]
          ]
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 18
        width  = 12
        height = 6
        properties = {
          title  = "Lambda parser runtime"
          region = var.aws_region
          view   = "timeSeries"
          metrics = [
            ["AWS/Lambda", "Errors", "FunctionName", aws_lambda_function.parser.function_name, { id = "m1", label = "errors", period = 300, stat = "Sum" }],
            ["AWS/Lambda", "Throttles", "FunctionName", aws_lambda_function.parser.function_name, { id = "m2", label = "throttles", period = 300, stat = "Sum" }],
            ["AWS/Lambda", "Duration", "FunctionName", aws_lambda_function.parser.function_name, { id = "m3", label = "duration p95", period = 300, stat = "p95", yAxis = "right" }]
          ]
        }
      },
      {
        type   = "metric"
        x      = 0
        y      = 24
        width  = 24
        height = 6
        properties = {
          title  = "Subscription delivery health"
          region = var.aws_region
          view   = "timeSeries"
          metrics = [
            ["AWS/Logs", "DeliveryErrors", "LogGroupName", aws_cloudwatch_log_group.bedrock_invocations.name, "DestinationType", "Lambda", "FilterName", local.bedrock_subscription_filter_name, { id = "m1", label = "delivery errors", period = 300, stat = "Sum" }],
            ["AWS/Logs", "DeliveryThrottling", "LogGroupName", aws_cloudwatch_log_group.bedrock_invocations.name, "DestinationType", "Lambda", "FilterName", local.bedrock_subscription_filter_name, { id = "m2", label = "delivery throttling", period = 300, stat = "Sum" }],
            ["AWS/Lambda", "Throttles", "FunctionName", aws_lambda_function.parser.function_name, { id = "m3", label = "parser throttles", period = 300, stat = "Sum" }]
          ]
        }
      }
    ]
  })
}
