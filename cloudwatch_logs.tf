resource "aws_cloudwatch_log_group" "bedrock_invocations" {
  name              = local.bedrock_log_group_name
  retention_in_days = 30
  kms_key_id        = aws_kms_key.cloudwatch_logs.arn
}

resource "aws_cloudwatch_log_group" "parser" {
  name              = "/aws/lambda/${local.parser_function_name}"
  retention_in_days = 30
  kms_key_id        = aws_kms_key.cloudwatch_logs.arn
}

resource "aws_cloudwatch_log_group" "burn_rate" {
  name              = "/aws/lambda/${local.burn_rate_function_name}"
  retention_in_days = 30
  kms_key_id        = aws_kms_key.cloudwatch_logs.arn
}

resource "aws_cloudwatch_log_group" "db_bootstrap" {
  name              = "/aws/lambda/${local.db_bootstrap_function_name}"
  retention_in_days = 30
  kms_key_id        = aws_kms_key.cloudwatch_logs.arn
}

resource "aws_cloudwatch_log_group" "pricing_sync" {
  name              = "/aws/lambda/${local.pricing_sync_function_name}"
  retention_in_days = 30
  kms_key_id        = aws_kms_key.cloudwatch_logs.arn
}

resource "aws_cloudwatch_log_group" "reconciliation" {
  name              = "/aws/lambda/${local.reconciliation_function_name}"
  retention_in_days = 30
  kms_key_id        = aws_kms_key.cloudwatch_logs.arn
}

resource "aws_cloudwatch_log_group" "replay" {
  name              = "/aws/lambda/${local.replay_function_name}"
  retention_in_days = 30
  kms_key_id        = aws_kms_key.cloudwatch_logs.arn
}
