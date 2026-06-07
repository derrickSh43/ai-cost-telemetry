data "archive_file" "burn_rate_lambda" {
  type        = "zip"
  source_dir  = "${path.module}/lambda_src/burn_rate"
  output_path = "${path.module}/build/burn_rate.zip"
}

resource "aws_lambda_function" "burn_rate" {
  function_name = local.burn_rate_function_name
  role          = aws_iam_role.burn_rate_lambda.arn

  filename         = data.archive_file.burn_rate_lambda.output_path
  source_code_hash = data.archive_file.burn_rate_lambda.output_base64sha256

  handler = "index.handler"
  runtime = "python3.12"

  memory_size = 256
  timeout     = 30

  environment {
    variables = {
      COLD_START_SPIKE_MIN_SPEND_USD = tostring(var.cold_start_spike_min_spend_usd)
      COLD_START_SPIKE_RATIO_VALUE   = tostring(var.cold_start_spike_ratio_value)
      ENVIRONMENT                    = var.environment
      METRIC_NAMESPACE               = var.metric_namespace
    }
  }

  depends_on = [
    aws_cloudwatch_log_group.burn_rate,
    aws_iam_role_policy.burn_rate_lambda
  ]
}

resource "aws_cloudwatch_event_rule" "burn_rate" {
  count = var.enable_burn_rate_schedule ? 1 : 0

  name                = "${local.name_prefix}-burn-rate"
  description         = "Calculate AI spend MA20, spike ratio, and projected daily spend"
  schedule_expression = "rate(5 minutes)"
}

resource "aws_cloudwatch_event_target" "burn_rate" {
  count = var.enable_burn_rate_schedule ? 1 : 0

  rule      = aws_cloudwatch_event_rule.burn_rate[0].name
  target_id = "burn-rate"
  arn       = aws_lambda_function.burn_rate.arn
}

resource "aws_lambda_permission" "eventbridge_burn_rate" {
  count = var.enable_burn_rate_schedule ? 1 : 0

  statement_id  = "AllowEventBridgeBurnRate"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.burn_rate.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.burn_rate[0].arn
}
