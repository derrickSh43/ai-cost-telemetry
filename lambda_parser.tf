data "archive_file" "parser_lambda" {
  type        = "zip"
  source_dir  = "${path.module}/lambda_src/parser"
  output_path = "${path.module}/build/parser.zip"
}

resource "aws_lambda_function" "parser" {
  function_name = local.parser_function_name
  role          = aws_iam_role.parser_lambda.arn

  filename         = data.archive_file.parser_lambda.output_path
  source_code_hash = data.archive_file.parser_lambda.output_base64sha256

  handler = "index.handler"
  runtime = "python3.12"

  memory_size = 512
  timeout     = 60

  reserved_concurrent_executions = var.parser_reserved_concurrency

  environment {
    variables = {
      DB_CLUSTER_ARN     = aws_rds_cluster.ledger.arn
      DB_NAME            = var.ledger_database_name
      DB_SECRET_ARN      = aws_rds_cluster.ledger.master_user_secret[0].secret_arn
      ENVIRONMENT        = var.environment
      FAILURE_PREFIX     = var.parser_failure_prefix
      METRIC_NAMESPACE   = var.metric_namespace
      NORMALIZED_PREFIX  = var.normalized_event_prefix
      RAW_ARCHIVE_BUCKET = aws_s3_bucket.raw_archive.bucket
      SERVICE_PROVIDER   = "aws_bedrock"
    }
  }

  depends_on = [
    aws_cloudwatch_log_group.parser,
    aws_iam_role_policy.parser_lambda
  ]
}

resource "aws_lambda_permission" "cloudwatch_logs_parser" {
  count = var.enable_log_subscription ? 1 : 0

  statement_id   = "AllowBedrockInvocationLogs"
  action         = "lambda:InvokeFunction"
  function_name  = aws_lambda_function.parser.function_name
  principal      = "logs.${var.aws_region}.amazonaws.com"
  source_arn     = "${aws_cloudwatch_log_group.bedrock_invocations.arn}:*"
  source_account = data.aws_caller_identity.current.account_id
}

resource "aws_cloudwatch_log_subscription_filter" "bedrock_to_parser" {
  count = var.enable_log_subscription ? 1 : 0

  name            = local.bedrock_subscription_filter_name
  log_group_name  = aws_cloudwatch_log_group.bedrock_invocations.name
  filter_pattern  = ""
  destination_arn = aws_lambda_function.parser.arn

  lifecycle {
    precondition {
      condition     = var.pricing_ready_for_ingestion
      error_message = "Set pricing_ready_for_ingestion=true only after model_pricing has reviewed Bedrock rates from pricing sync or pricing/model_pricing_seed.json."
    }
  }

  depends_on = [
    aws_lambda_permission.cloudwatch_logs_parser
  ]
}
