output "raw_archive_bucket" {
  description = "S3 bucket containing raw Bedrock logs, normalized events, and parser failures."
  value       = aws_s3_bucket.raw_archive.bucket
}

output "cur_archive_bucket" {
  description = "S3 bucket for CUR exports and Athena query results."
  value       = aws_s3_bucket.cur_archive.bucket
}

output "bedrock_invocation_log_group" {
  description = "CloudWatch log group used as Bedrock invocation logging destination."
  value       = aws_cloudwatch_log_group.bedrock_invocations.name
}

output "parser_lambda_function_name" {
  description = "Parser Lambda function name."
  value       = aws_lambda_function.parser.function_name
}

output "burn_rate_lambda_function_name" {
  description = "Burn-rate Lambda function name."
  value       = aws_lambda_function.burn_rate.function_name
}

output "db_bootstrap_lambda_function_name" {
  description = "Database bootstrap Lambda function name."
  value       = aws_lambda_function.db_bootstrap.function_name
}

output "pricing_sync_lambda_function_name" {
  description = "Pricing sync Lambda function name."
  value       = aws_lambda_function.pricing_sync.function_name
}

output "replay_lambda_function_name" {
  description = "Parser failure replay Lambda function name."
  value       = aws_lambda_function.replay.function_name
}

output "ledger_cluster_arn" {
  description = "Aurora PostgreSQL-compatible ledger cluster ARN."
  value       = aws_rds_cluster.ledger.arn
}

output "ledger_secret_arn" {
  description = "RDS-managed Secrets Manager secret ARN for the ledger master user."
  value       = aws_rds_cluster.ledger.master_user_secret[0].secret_arn
  sensitive   = true
}

output "cloudwatch_dashboard_name" {
  description = "CloudWatch dashboard name."
  value       = try(aws_cloudwatch_dashboard.bedrock_cost[0].dashboard_name, null)
}

output "alert_topic_arn" {
  description = "SNS alert topic ARN."
  value       = aws_sns_topic.alerts.arn
}

output "staged_enablement" {
  description = "Suggested staged switches after first successful apply."
  value = {
    enable_bedrock_logging      = "Set true after confirming no existing Bedrock logging config needs import."
    db_bootstrap                = "Invoke the DB bootstrap Lambda after the first apply and before ingestion."
    pricing_ready_for_ingestion = "Set true only after model_pricing has reviewed rates from pricing sync or the seed file."
    enable_log_subscription     = "Set true after pricing_ready_for_ingestion is true."
    enable_cur_export           = "Set true only in the billing/management account with required CUR permissions."
  }
}
