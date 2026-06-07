variable "project_name" {
  description = "Short name used in AWS resource names."
  type        = string
  default     = "ai-cost-telemetry"
}

variable "environment" {
  description = "Deployment environment label used in names, tags, and metric dimensions."
  type        = string
  default     = "dev"

  validation {
    condition     = can(regex("^[a-z0-9-]+$", var.environment))
    error_message = "environment must contain only lowercase letters, numbers, and hyphens."
  }
}

variable "aws_region" {
  description = "Region for Bedrock telemetry, CloudWatch, Lambda, S3, and RDS resources."
  type        = string
  default     = "us-east-1"
}

variable "billing_region" {
  description = "Region used by the AWS Billing and Cost Management Data Exports API."
  type        = string
  default     = "us-east-1"
}

variable "enable_bedrock_logging" {
  description = "Enable the account/Region Bedrock model invocation logging configuration. Import an existing configuration first if one already exists."
  type        = bool
  default     = false
}

variable "enable_log_subscription" {
  description = "Enable the CloudWatch Logs subscription that invokes the parser Lambda."
  type        = bool
  default     = false
}

variable "pricing_ready_for_ingestion" {
  description = "Set true only after model_pricing contains reviewed rates from the seed file or pricing sync."
  type        = bool
  default     = false
}

variable "enable_burn_rate_schedule" {
  description = "Run the burn-rate Lambda every five minutes."
  type        = bool
  default     = true
}

variable "enable_pricing_sync_schedule" {
  description = "Run the AWS Price List sync Lambda on a schedule. Leave false until synced rows are reviewed for your Bedrock models."
  type        = bool
  default     = false
}

variable "pricing_sync_schedule_expression" {
  description = "EventBridge schedule expression for AWS Price List sync."
  type        = string
  default     = "rate(1 day)"
}

variable "pricing_api_region" {
  description = "AWS Price List API endpoint Region. This is independent of Bedrock usage Region."
  type        = string
  default     = "us-east-1"
}

variable "pricing_service_codes" {
  description = "AWS Price List service codes searched for Bedrock model token pricing."
  type        = list(string)
  default = [
    "AmazonBedrockFoundationModels",
    "AmazonBedrock",
    "AmazonBedrockService"
  ]
}

variable "pricing_sync_max_products_per_service" {
  description = "Safety cap for products read per service code during each pricing sync run."
  type        = number
  default     = 5000
}

variable "pricing_sync_prefix" {
  description = "S3 prefix for AWS Price List raw and normalized pricing sync outputs."
  type        = string
  default     = "pricing/aws-price-list"
}

variable "enable_cur_export" {
  description = "Create a CUR 2.0 Data Export. Usually this must run from the billing or management account."
  type        = bool
  default     = false
}

variable "enable_cur_reconciliation" {
  description = "Deploy and schedule the optional daily CUR reconciliation Lambda."
  type        = bool
  default     = false
}

variable "enable_dashboard" {
  description = "Create the CloudWatch operational dashboard."
  type        = bool
  default     = true
}

variable "enable_alarms" {
  description = "Create CloudWatch alarms for spend spikes and telemetry health."
  type        = bool
  default     = true
}

variable "alert_email_addresses" {
  description = "Email endpoints subscribed to the SNS alert topic. Each subscription must be confirmed by email."
  type        = set(string)
  default     = []
}

variable "metric_namespace" {
  description = "CloudWatch namespace for calculated AI cost metrics."
  type        = string
  default     = "AI/BedrockCost"
}

variable "warning_spike_ratio_threshold" {
  description = "Warning alarm threshold for current 5-minute spend divided by MA20 spend."
  type        = number
  default     = 3
}

variable "critical_spike_ratio_threshold" {
  description = "Critical alarm threshold for current 5-minute spend divided by MA20 spend."
  type        = number
  default     = 5
}

variable "cold_start_spike_min_spend_usd" {
  description = "Minimum current 5-minute spend that is considered a spike when MA20 is zero."
  type        = number
  default     = 1
}

variable "cold_start_spike_ratio_value" {
  description = "Spike ratio published when current spend exceeds cold_start_spike_min_spend_usd and MA20 is zero."
  type        = number
  default     = 5
}

variable "daily_budget_usd" {
  description = "Projected daily spend alarm threshold in USD."
  type        = number
  default     = 100
}

variable "vpc_cidr" {
  description = "CIDR block for the private telemetry VPC."
  type        = string
  default     = "10.42.0.0/16"
}

variable "private_subnet_cidrs" {
  description = "Private subnet CIDRs used for the RDS PostgreSQL-compatible ledger."
  type        = list(string)
  default     = ["10.42.1.0/24", "10.42.2.0/24"]
}

variable "aurora_postgresql_engine_version" {
  description = "Aurora PostgreSQL engine version. Null lets AWS choose a compatible default."
  type        = string
  default     = null
}

variable "ledger_database_name" {
  description = "Database name for the AI cost ledger."
  type        = string
  default     = "aicostledger"
}

variable "ledger_master_username" {
  description = "Master username for the ledger cluster. The password is managed by Secrets Manager."
  type        = string
  default     = "ledger_admin"
}

variable "serverless_min_capacity" {
  description = "Aurora Serverless v2 minimum ACU."
  type        = number
  default     = 0.5
}

variable "serverless_max_capacity" {
  description = "Aurora Serverless v2 maximum ACU."
  type        = number
  default     = 4
}

variable "rds_backup_retention_days" {
  description = "RDS backup retention period."
  type        = number
  default     = 7
}

variable "enable_deletion_protection" {
  description = "Enable deletion protection for the ledger cluster."
  type        = bool
  default     = false
}

variable "skip_final_snapshot" {
  description = "Skip final RDS snapshot on destroy. Set false for production."
  type        = bool
  default     = true
}

variable "force_destroy_buckets" {
  description = "Allow Terraform destroy to delete non-empty S3 buckets. Keep false for production."
  type        = bool
  default     = false
}

variable "bedrock_raw_log_prefix" {
  description = "S3 prefix for raw Bedrock invocation logs delivered by Bedrock."
  type        = string
  default     = "bedrock/raw"
}

variable "normalized_event_prefix" {
  description = "S3 prefix for normalized cost events written by the parser Lambda."
  type        = string
  default     = "bedrock/normalized"
}

variable "parser_failure_prefix" {
  description = "S3 prefix for parser failure records."
  type        = string
  default     = "bedrock/parser-failures"
}

variable "raw_archive_retention_days" {
  description = "Lifecycle expiration for raw and normalized telemetry archive objects."
  type        = number
  default     = 365
}

variable "cur_archive_retention_days" {
  description = "Lifecycle expiration for CUR and Athena output objects."
  type        = number
  default     = 2555
}

variable "bedrock_text_data_delivery_enabled" {
  description = "Include text model invocation data in Bedrock logs. This may include prompts and responses."
  type        = bool
  default     = true
}

variable "bedrock_image_data_delivery_enabled" {
  description = "Include image invocation data in Bedrock logs."
  type        = bool
  default     = false
}

variable "bedrock_embedding_data_delivery_enabled" {
  description = "Include embedding invocation data in Bedrock logs."
  type        = bool
  default     = true
}

variable "bedrock_video_data_delivery_enabled" {
  description = "Include video invocation data in Bedrock logs."
  type        = bool
  default     = false
}

variable "model_pricing_seed_file" {
  description = "Relative path to a JSON array of pricing rows used by the parser to seed model_pricing."
  type        = string
  default     = "pricing/model_pricing_seed.json"
}

variable "parser_reserved_concurrency" {
  description = "Reserved concurrency for the parser Lambda. Tune from DeliveryThrottling and Lambda Throttles alarms. Use null to leave unreserved."
  type        = number
  default     = 25
}

variable "cur_query_statement" {
  description = "SQL query used by CUR 2.0 Data Exports."
  type        = string
  default     = "SELECT identity_line_item_id, identity_time_interval, line_item_product_code, line_item_usage_account_id, line_item_unblended_cost, line_item_usage_amount FROM COST_AND_USAGE_REPORT WHERE line_item_product_code = 'AmazonBedrock'"
}

variable "cur_athena_table_name" {
  description = "Athena table name used by the optional reconciliation Lambda. Create or crawl this table after CUR files are delivered."
  type        = string
  default     = "bedrock_cur"
}
