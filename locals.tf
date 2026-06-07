locals {
  sanitized_project     = replace(lower(var.project_name), "/[^a-z0-9-]/", "-")
  sanitized_environment = replace(lower(var.environment), "/[^a-z0-9-]/", "-")
  name_prefix           = substr("${local.sanitized_project}-${local.sanitized_environment}", 0, 40)

  common_tags = {
    Application = "ai-cost-telemetry"
    Environment = var.environment
    ManagedBy   = "terraform"
    Project     = var.project_name
  }

  account_region_bucket_stem = substr("${local.name_prefix}-${data.aws_caller_identity.current.account_id}-${var.aws_region}", 0, 50)
  raw_archive_bucket_name    = "${local.account_region_bucket_stem}-raw"
  cur_archive_bucket_name    = "${local.account_region_bucket_stem}-cur"

  bedrock_log_group_name           = "/aws/bedrock/modelinvocations/${local.name_prefix}"
  parser_function_name             = "${local.name_prefix}-parser"
  burn_rate_function_name          = "${local.name_prefix}-burn-rate"
  db_bootstrap_function_name       = "${local.name_prefix}-db-bootstrap"
  pricing_sync_function_name       = "${local.name_prefix}-pricing-sync"
  reconciliation_function_name     = "${local.name_prefix}-reconciliation"
  replay_function_name             = "${local.name_prefix}-replay"
  bedrock_subscription_filter_name = "${local.name_prefix}-bedrock-to-parser"

  dashboard_name        = replace("${local.name_prefix}-bedrock-cost", "-", "_")
  db_cluster_identifier = substr("${local.name_prefix}-ledger", 0, 63)
}
