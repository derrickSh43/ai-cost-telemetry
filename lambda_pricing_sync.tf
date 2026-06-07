data "archive_file" "pricing_sync_lambda" {
  type        = "zip"
  source_dir  = "${path.module}/lambda_src/pricing_sync"
  output_path = "${path.module}/build/pricing_sync.zip"
}

resource "aws_lambda_function" "pricing_sync" {
  function_name = local.pricing_sync_function_name
  role          = aws_iam_role.pricing_sync_lambda.arn

  filename         = data.archive_file.pricing_sync_lambda.output_path
  source_code_hash = data.archive_file.pricing_sync_lambda.output_base64sha256

  handler = "index.handler"
  runtime = "python3.12"

  memory_size = 512
  timeout     = 300

  environment {
    variables = {
      BEDROCK_REGION           = var.aws_region
      DB_CLUSTER_ARN           = aws_rds_cluster.ledger.arn
      DB_NAME                  = var.ledger_database_name
      DB_SECRET_ARN            = aws_rds_cluster.ledger.master_user_secret[0].secret_arn
      ENVIRONMENT              = var.environment
      MAX_PRODUCTS_PER_SERVICE = tostring(var.pricing_sync_max_products_per_service)
      METRIC_NAMESPACE         = var.metric_namespace
      PRICING_API_REGION       = var.pricing_api_region
      PRICING_SYNC_BUCKET      = aws_s3_bucket.raw_archive.bucket
      PRICING_SYNC_PREFIX      = var.pricing_sync_prefix
      SERVICE_CODES            = jsonencode(var.pricing_service_codes)
      SERVICE_PROVIDER         = "aws_bedrock"
    }
  }

  depends_on = [
    aws_cloudwatch_log_group.pricing_sync,
    aws_iam_role_policy.pricing_sync_lambda
  ]
}

resource "aws_cloudwatch_event_rule" "pricing_sync" {
  count = var.enable_pricing_sync_schedule ? 1 : 0

  name                = "${local.name_prefix}-pricing-sync"
  description         = "Sync AWS Price List rows for Bedrock model token pricing"
  schedule_expression = var.pricing_sync_schedule_expression
}

resource "aws_cloudwatch_event_target" "pricing_sync" {
  count = var.enable_pricing_sync_schedule ? 1 : 0

  rule      = aws_cloudwatch_event_rule.pricing_sync[0].name
  target_id = "pricing-sync"
  arn       = aws_lambda_function.pricing_sync.arn
}

resource "aws_lambda_permission" "eventbridge_pricing_sync" {
  count = var.enable_pricing_sync_schedule ? 1 : 0

  statement_id  = "AllowEventBridgePricingSync"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.pricing_sync.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.pricing_sync[0].arn
}

