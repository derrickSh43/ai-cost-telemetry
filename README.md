# AI Cost Telemetry — AWS Bedrock

## The Problem

AWS Bedrock charges by token, but it doesn't tell you what each invocation actually costs in real time. The native billing data arrives in Cost and Usage Reports (CUR) with up to a 24-hour lag, is aggregated at the account level, and carries no context about which workflow, team, or agent triggered the spend. When you're running multiple AI workloads in production — agents, batch pipelines, user-facing features — you have no way to see a cost spike as it happens, no way to attribute spend to the team or workflow that caused it, and no way to know whether what you calculated internally matches what AWS will actually bill you.

## How It Works

This Terraform root deploys an event-driven pipeline that intercepts every AWS Bedrock model invocation at the moment it completes, calculates its cost from token counts against a versioned pricing table, writes a structured record to a PostgreSQL ledger, and publishes CloudWatch metrics that drive a real-time dashboard and spend-spike alarms. A separate burn-rate Lambda runs every five minutes to compute a moving-average baseline and a spike ratio, so alarms are sensitive to sudden changes in spend rate rather than just raw dollar thresholds. An optional daily reconciliation Lambda queries what the internal ledger calculated against what AWS actually billed via CUR, surfaces the variance, and publishes it as a CloudWatch metric. The whole stack is deployed incrementally — logging, ingestion, pricing, and reconciliation are each gated by a feature flag so you can bring it up safely against a live account.

## Spend Attribution

Callers pass a `requestMetadata` object with their Bedrock request. Bedrock includes it in the invocation log, the parser extracts it, and the values — `workflow_id`, `team`, `environment`, `agent_run_id` — are written as columns on every `ai_cost_events` row. That makes spend breakdowns by team or workflow straightforward aggregations on the ledger, with no join back to billing data. The parser also publishes `EstimatedCostUSD` dimensioned by `WorkflowId` in CloudWatch, so the dashboard surfaces top workflows by spend in near real time.

Invocations without `requestMetadata` are recorded with null attribution fields and roll up under the environment dimension only. See [Bedrock Request Metadata for Attribution](#bedrock-request-metadata-for-attribution) for the expected format.

## Data Flow

```
AWS Bedrock
  │  model invocation completes
  ▼
CloudWatch Logs  ──────────────────────────────────────────►  S3 raw archive
  │  subscription filter                                        (bedrock/raw/…)
  ▼
Parser Lambda  (per-invocation)
  │  1. decode & gunzip CloudWatch payload
  │  2. extract token counts (input, output, cache read, cache write)
  │  3. read requestMetadata for attribution (workflow_id, team, environment, agent_run_id)
  │  4. look up price from model_pricing table (region → wildcard fallback)
  │  5. calculate cost = Σ (token_count / 1M × rate)
  │  6. write normalized event JSON to S3  (bedrock/normalized/year=…/month=…/day=…/)
  │  7. upsert into ai_cost_events in Aurora (idempotent on source_request_id)
  │  8. publish CloudWatch metrics (EstimatedCostUSD, tokens, invocation count)
  │     dimensioned by: Environment · ModelId · WorkflowId
  │  on event failure → write to S3 failure prefix, emit ParserErrorCount metric
  ▼
Aurora PostgreSQL ledger
  ├── model_pricing          versioned per-model, per-region token rates
  ├── ai_cost_events         one row per Bedrock invocation
  └── cost_reconciliation_runs  daily internal-vs-billed variance

Burn Rate Lambda  (every 5 minutes, EventBridge)
  │  reads last 125 min of EstimatedCostUSD from CloudWatch
  │  computes MA20 (20-period moving average) and spike_ratio = current / MA20
  │  computes projected_daily_spend = MA20 × 288
  └► publishes EstimatedCostMA20USD · CostSpikeRatio · ProjectedDailySpendUSD

CloudWatch Alarms → SNS → email
  ├── CostSpikeRatio > warning threshold (default 3×) for 2 consecutive periods
  ├── CostSpikeRatio > critical threshold (default 5×) for 1 period
  ├── ProjectedDailySpendUSD > daily budget (default $100)
  ├── ParserErrorCount > 0
  ├── PricingLookupMissCount > 0
  └── Lambda parser Errors > 0

Reconciliation Lambda  (08:30 UTC daily, optional)
  │  queries Aurora for yesterday's calculated_cost_usd
  │  queries Athena (CUR 2.0 export) for yesterday's line_item_unblended_cost
  │  computes variance in dollars and percent
  │  upserts into cost_reconciliation_runs
  └► publishes BillingVarianceUSD metric
```

## Deployment

### Prerequisites

- Terraform >= 1.5
- AWS credentials with permissions to create IAM, Lambda, RDS, S3, CloudWatch, KMS, SNS, Glue, Athena, and Bedrock logging resources
- If `enable_cur_export = true`, credentials must cover the AWS billing/management account and include `bcm-data-exports:*` and `cur:PutReportDefinition`

### Initial Apply

Copy and edit the variables file:

```
cp terraform.tfvars.example terraform.tfvars
```

On the first apply, keep ingestion disabled until the stack is healthy and pricing is seeded:

```hcl
enable_bedrock_logging      = false
enable_log_subscription     = false
pricing_ready_for_ingestion = false
```

```
terraform init
terraform plan
terraform apply
```

### Bootstrap the Ledger

Run the DB bootstrap Lambda to create the schema and load the initial pricing seed:

```
aws lambda invoke \
  --function-name <db_bootstrap_lambda_function_name> \
  db-bootstrap-output.json
```

### Seed Pricing

`pricing/model_pricing_seed.json` is intentionally empty. The parser records every event with `pricing_found = false` and emits `PricingLookupMissCount` metrics until verified rates are present. Add a row per model per token type:

```json
[
  {
    "provider": "aws_bedrock",
    "model_id": "anthropic.claude-3-5-sonnet-20241022-v2:0",
    "region": "us-east-1",
    "service_tier": "default",
    "token_type": "input",
    "price_per_1m_tokens": 3.0,
    "effective_start_date": "2026-01-01T00:00:00Z",
    "effective_end_date": null,
    "pricing_version": "2026-01-01"
  }
]
```

Valid `token_type` values: `input`, `output`, `cache_read`, `cache_write`.

Use `region = "*"` for models with uniform pricing across regions.

### Pricing Sync Lambda (optional)

The stack includes a pricing sync Lambda that queries the AWS Price List API, compares against the latest known rates, and appends new `model_pricing` rows only when a rate has changed. It is conservative — it writes a row only when it can resolve all required fields (model ID, region, service tier, token type, price).

Invoke manually after the first apply to verify the mappings before enabling the schedule:

```
aws lambda invoke \
  --function-name <pricing_sync_lambda_function_name> \
  pricing-sync-output.json
```

Review the output, then enable the schedule if the generated rows look correct:

```hcl
enable_pricing_sync_schedule = true
```

### Enable Ingestion

If Bedrock invocation logging already exists in the account and region, import it before enabling `enable_bedrock_logging` to avoid a conflict:

```
terraform import aws_bedrock_model_invocation_logging_configuration.this <region>
```

Then enable ingestion:

```hcl
enable_bedrock_logging      = true
enable_log_subscription     = true
pricing_ready_for_ingestion = true
```

```
terraform apply
```

## Bedrock Request Metadata for Attribution

Callers can pass a `requestMetadata` object in their Bedrock API call. The parser reads these fields and writes them to the ledger and CloudWatch dimensions:

```json
{
  "workflow_id": "support_agent",
  "team": "support-platform",
  "environment": "prod",
  "agent_run_id": "run_123"
}
```

CloudWatch metrics are dimensioned on `Environment`, `ModelId`, and `WorkflowId`. Without metadata, all invocations roll up under the environment dimension only.

## Replaying Parser Failures

Failed log events are written to the parser failure S3 prefix. To re-drive them:

```
aws lambda invoke \
  --function-name <replay_lambda_function_name> \
  --payload '{ "limit": 100 }' \
  replay-output.json
```

Metric publishing is off by default during replay so replayed events don't inflate CloudWatch cost metrics. Set `"publish_metrics": true` in the payload only if you intentionally want replayed events to affect the metrics.

## CUR Reconciliation (optional)

`enable_cur_export = true` creates a CUR 2.0 Data Export filtered to Bedrock line items. This typically runs from the AWS billing or management account.

`enable_cur_reconciliation = true` deploys the daily reconciliation Lambda and Athena workgroup. You still need to create or crawl an Athena table over the delivered CUR files and set:

```hcl
cur_athena_table_name = "bedrock_cur"
```

The reconciliation Lambda runs at 08:30 UTC daily by default. It surfaces variance between the internal ledger total and the AWS-billed total as both a ledger record and a `BillingVarianceUSD` CloudWatch metric.

## Variables Reference

| Variable | Default | Description |
|---|---|---|
| `project_name` | `ai-cost-telemetry` | Short name used in resource names |
| `environment` | `dev` | Deployment environment label; used in names, tags, and metric dimensions |
| `aws_region` | `us-east-1` | Region for Bedrock, Lambda, RDS, CloudWatch, and S3 resources |
| `billing_region` | `us-east-1` | Region for the Billing and Cost Management Data Exports API |
| `enable_bedrock_logging` | `false` | Enable Bedrock model invocation logging configuration |
| `enable_log_subscription` | `false` | Enable the CloudWatch Logs subscription that invokes the parser |
| `enable_burn_rate_schedule` | `true` | Run the burn-rate Lambda every five minutes |
| `enable_cur_export` | `false` | Create a CUR 2.0 Data Export |
| `enable_cur_reconciliation` | `false` | Deploy the daily reconciliation Lambda |
| `enable_dashboard` | `true` | Create the CloudWatch operational dashboard |
| `enable_alarms` | `true` | Create CloudWatch spend and health alarms |
| `alert_email_addresses` | `[]` | Email addresses subscribed to the SNS alert topic |
| `metric_namespace` | `AI/BedrockCost` | CloudWatch namespace for calculated cost metrics |
| `warning_spike_ratio_threshold` | `3` | Warning alarm: current 5-min spend ÷ MA20 |
| `critical_spike_ratio_threshold` | `5` | Critical alarm: current 5-min spend ÷ MA20 |
| `daily_budget_usd` | `100` | Projected daily spend alarm threshold in USD |
| `parser_reserved_concurrency` | `25` | Reserved concurrency for the parser Lambda |
| `serverless_min_capacity` | `0.5` | Aurora Serverless v2 minimum ACU |
| `serverless_max_capacity` | `4` | Aurora Serverless v2 maximum ACU |
| `rds_backup_retention_days` | `7` | RDS backup retention period in days |
| `raw_archive_retention_days` | `365` | S3 lifecycle expiration for raw and normalized telemetry objects |
| `cur_archive_retention_days` | `2555` | S3 lifecycle expiration for CUR and Athena output objects |
| `bedrock_text_data_delivery_enabled` | `true` | Include text invocation data in Bedrock logs (includes prompts and responses) |
| `bedrock_image_data_delivery_enabled` | `false` | Include image invocation data in Bedrock logs |
| `bedrock_embedding_data_delivery_enabled` | `true` | Include embedding invocation data in Bedrock logs |
| `force_destroy_buckets` | `false` | Allow Terraform destroy to delete non-empty S3 buckets |
| `enable_deletion_protection` | `false` | Enable deletion protection on the Aurora cluster |
| `skip_final_snapshot` | `true` | Skip final RDS snapshot on destroy — set false for production |

## Database Schema

Three tables in the Aurora PostgreSQL ledger:

**`model_pricing`** — versioned token rates keyed by provider, model, region, service tier, token type, and effective date range. The parser queries this on every invocation, checking the exact region first and falling back to `region = '*'`. Pricing rows have explicit effective start and end dates so rate changes are tracked over time without overwriting historical records.

**`ai_cost_events`** — one row per Bedrock invocation. Stores token counts by type, the rates used, the calculated cost, attribution dimensions from request metadata, the originating CloudWatch log group and stream, and an S3 URI pointing to the normalized event JSON. The full raw Bedrock payload is not stored in Aurora; only identifiers and pointers are kept. Indexed on `invocation_timestamp`, `(model_id, invocation_timestamp)`, and `(workflow_id, invocation_timestamp)`.

**`cost_reconciliation_runs`** — one row per daily reconciliation run, storing the internal calculated total, the AWS-billed total from CUR, and the variance in both dollars and percent.

## Design Notes

**Idempotency.** The parser generates a deterministic `event_id` from a SHA-256 of the Bedrock request ID. The ledger upsert uses `ON CONFLICT (source_request_id) DO UPDATE`, so replaying the same invocation updates the existing row rather than inserting a duplicate. Normalized S3 objects use the same deterministic key, so replay produces stable file paths. CloudWatch metric publishing is not idempotent; replay Lambda disables it by default.

**Partial batch handling.** The parser processes each log event independently within a CloudWatch Logs batch. Events that fail are archived to the failure prefix and counted as `ParserErrorCount`. Successfully processed events in the same batch are committed. The Lambda returns success for partial batches to avoid CloudWatch Logs retrying the full batch and re-publishing metrics for already-processed events.

**Pricing lookup.** The parser checks the invocation region first, then falls back to `region = '*'`. It selects the most recent effective pricing row for the invocation timestamp. If pricing is incomplete for any token type that has a non-zero count, the event is recorded with `pricing_found = false` and a miss metric is emitted.

**Metric batching.** CloudWatch metrics are accumulated across all events in a batch and flushed in a single set of `put_metric_data` calls at the end of each Lambda invocation rather than per event.

**Spike detection from zero.** When MA20 is zero (no recent spend history), the burn-rate Lambda uses configurable floor values (`cold_start_spike_min_spend_usd`, `cold_start_spike_ratio_value`) so spike alarms can fire even during the first activity after a quiet period.

**RDS Data API.** The parser uses the RDS Data API over HTTP rather than a direct PostgreSQL connection. This avoids connection pooling complexity and keeps the Lambda outside the VPC, at the cost of higher per-call latency compared to a persistent connection.

**Terraform state.** State is local by default. Configure an encrypted S3 backend with DynamoDB locking before deploying to a shared or production environment.

## Security

- Bedrock logs can contain full prompt and response text when `bedrock_text_data_delivery_enabled = true`. The raw log S3 bucket and CloudWatch log group should be restricted to trusted operators. Review IAM policies before granting broader access.
- The Aurora cluster is not publicly accessible. Lambda reaches it via the RDS Data API; no VPC networking or native database driver is required in the Lambda package.
- All S3 buckets enforce TLS-only access, block public access, and use KMS encryption. The raw archive, Aurora cluster, and CloudWatch log groups each use separate KMS keys.
- Bedrock logging and the CloudWatch Logs subscription are enabled by separate feature flags, so the stack can be fully deployed and validated before any invocation data starts flowing.
