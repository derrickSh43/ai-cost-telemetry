data "archive_file" "reconciliation_lambda" {
  count = var.enable_cur_reconciliation ? 1 : 0

  type        = "zip"
  source_dir  = "${path.module}/lambda_src/reconciliation"
  output_path = "${path.module}/build/reconciliation.zip"
}

resource "aws_lambda_function" "reconciliation" {
  count = var.enable_cur_reconciliation ? 1 : 0

  function_name = local.reconciliation_function_name
  role          = aws_iam_role.reconciliation_lambda[0].arn

  filename         = data.archive_file.reconciliation_lambda[0].output_path
  source_code_hash = data.archive_file.reconciliation_lambda[0].output_base64sha256

  handler = "index.handler"
  runtime = "python3.12"

  memory_size = 256
  timeout     = 120

  environment {
    variables = {
      ATHENA_DATABASE  = aws_glue_catalog_database.cur.name
      ATHENA_TABLE     = var.cur_athena_table_name
      ATHENA_WORKGROUP = aws_athena_workgroup.reconciliation.name
      DB_CLUSTER_ARN   = aws_rds_cluster.ledger.arn
      DB_NAME          = var.ledger_database_name
      DB_SECRET_ARN    = aws_rds_cluster.ledger.master_user_secret[0].secret_arn
      ENVIRONMENT      = var.environment
      METRIC_NAMESPACE = var.metric_namespace
      SERVICE_PROVIDER = "aws_bedrock"
    }
  }

  depends_on = [
    aws_cloudwatch_log_group.reconciliation,
    aws_iam_role_policy.reconciliation_lambda
  ]
}

resource "aws_cloudwatch_event_rule" "reconciliation" {
  count = var.enable_cur_reconciliation ? 1 : 0

  name                = "${local.name_prefix}-daily-reconciliation"
  description         = "Daily internal ledger vs CUR reconciliation"
  schedule_expression = "cron(30 8 * * ? *)"
}

resource "aws_cloudwatch_event_target" "reconciliation" {
  count = var.enable_cur_reconciliation ? 1 : 0

  rule      = aws_cloudwatch_event_rule.reconciliation[0].name
  target_id = "reconciliation"
  arn       = aws_lambda_function.reconciliation[0].arn
}

resource "aws_lambda_permission" "eventbridge_reconciliation" {
  count = var.enable_cur_reconciliation ? 1 : 0

  statement_id  = "AllowEventBridgeReconciliation"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.reconciliation[0].function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.reconciliation[0].arn
}

