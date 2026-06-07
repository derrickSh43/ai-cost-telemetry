import json
import os

import boto3


DB_CLUSTER_ARN = os.environ["DB_CLUSTER_ARN"]
DB_NAME = os.environ["DB_NAME"]
DB_SECRET_ARN = os.environ["DB_SECRET_ARN"]
PRICING_BUCKET = os.environ["PRICING_BUCKET"]
PRICING_KEY = os.environ["PRICING_KEY"]
SERVICE_PROVIDER = os.environ.get("SERVICE_PROVIDER", "aws_bedrock")

rds = boto3.client("rds-data")
s3 = boto3.client("s3")


SCHEMA_STATEMENTS = [
    """
    CREATE TABLE IF NOT EXISTS model_pricing (
      provider text NOT NULL,
      model_id text NOT NULL,
      region text NOT NULL,
      service_tier text NOT NULL DEFAULT 'default',
      token_type text NOT NULL,
      price_per_1m_tokens numeric(18, 8) NOT NULL,
      effective_start_date timestamptz NOT NULL,
      effective_end_date timestamptz NULL,
      pricing_version text NOT NULL,
      created_at timestamptz NOT NULL DEFAULT now(),
      PRIMARY KEY (
        provider,
        model_id,
        region,
        service_tier,
        token_type,
        effective_start_date,
        pricing_version
      )
    )
    """,
    """
    CREATE TABLE IF NOT EXISTS ai_cost_events (
      event_id text PRIMARY KEY,
      source_request_id text UNIQUE NOT NULL,
      invocation_timestamp timestamptz NOT NULL,
      ingested_at timestamptz NOT NULL DEFAULT now(),
      provider text NOT NULL,
      model_id text NOT NULL,
      region text NOT NULL,
      operation text NULL,
      workflow_id text NULL,
      team text NULL,
      environment text NULL,
      agent_run_id text NULL,
      input_tokens bigint NOT NULL DEFAULT 0,
      output_tokens bigint NOT NULL DEFAULT 0,
      cache_read_tokens bigint NOT NULL DEFAULT 0,
      cache_write_tokens bigint NOT NULL DEFAULT 0,
      input_rate_per_1m numeric(18, 8) NULL,
      output_rate_per_1m numeric(18, 8) NULL,
      cache_read_rate_per_1m numeric(18, 8) NULL,
      cache_write_rate_per_1m numeric(18, 8) NULL,
      calculated_cost_usd numeric(18, 10) NOT NULL,
      pricing_version text NULL,
      pricing_found boolean NOT NULL DEFAULT false,
      raw_log_group text NULL,
      raw_log_stream text NULL,
      normalized_s3_uri text NULL,
      raw_log_event_id text NULL
    )
    """,
    "ALTER TABLE ai_cost_events ADD COLUMN IF NOT EXISTS raw_log_event_id text",
    "ALTER TABLE ai_cost_events DROP COLUMN IF EXISTS raw_event",
    "CREATE INDEX IF NOT EXISTS idx_ai_cost_events_time ON ai_cost_events (invocation_timestamp)",
    "CREATE INDEX IF NOT EXISTS idx_ai_cost_events_model_time ON ai_cost_events (model_id, invocation_timestamp)",
    "CREATE INDEX IF NOT EXISTS idx_ai_cost_events_workflow_time ON ai_cost_events (workflow_id, invocation_timestamp)",
    """
    CREATE TABLE IF NOT EXISTS cost_reconciliation_runs (
      run_id text PRIMARY KEY,
      reconciliation_date date NOT NULL,
      provider text NOT NULL,
      environment text NOT NULL,
      internal_cost_usd numeric(18, 10) NOT NULL,
      billed_cost_usd numeric(18, 10) NOT NULL,
      variance_usd numeric(18, 10) NOT NULL,
      variance_percent numeric(18, 8) NULL,
      created_at timestamptz NOT NULL DEFAULT now()
    )
    """,
    """
    CREATE TABLE IF NOT EXISTS pricing_sync_runs (
      run_id text PRIMARY KEY,
      source text NOT NULL,
      status text NOT NULL,
      extracted_rows integer NOT NULL,
      changed_rows integer NOT NULL,
      skipped_rows integer NOT NULL,
      raw_snapshot_s3_uri text NULL,
      normalized_snapshot_s3_uri text NULL,
      created_at timestamptz NOT NULL DEFAULT now()
    )
    """,
]


def handler(event, context):
    for statement in SCHEMA_STATEMENTS:
        execute(statement)

    seeded = seed_pricing()
    return {"schema_statements": len(SCHEMA_STATEMENTS), "pricing_rows_seeded": seeded}


def seed_pricing():
    response = s3.get_object(Bucket=PRICING_BUCKET, Key=PRICING_KEY)
    rows = json.loads(response["Body"].read().decode("utf-8"))
    seeded = 0

    for row in rows:
        execute(
            """
            INSERT INTO model_pricing (
              provider,
              model_id,
              region,
              service_tier,
              token_type,
              price_per_1m_tokens,
              effective_start_date,
              effective_end_date,
              pricing_version
            )
            VALUES (
              :provider,
              :model_id,
              :region,
              :service_tier,
              :token_type,
              CAST(:price_per_1m_tokens AS numeric),
              CAST(:effective_start_date AS timestamptz),
              CAST(:effective_end_date AS timestamptz),
              :pricing_version
            )
            ON CONFLICT (
              provider,
              model_id,
              region,
              service_tier,
              token_type,
              effective_start_date,
              pricing_version
            )
            DO UPDATE SET
              price_per_1m_tokens = EXCLUDED.price_per_1m_tokens,
              effective_end_date = EXCLUDED.effective_end_date
            """,
            {
                "provider": row.get("provider", SERVICE_PROVIDER),
                "model_id": row["model_id"],
                "region": row.get("region", "*"),
                "service_tier": row.get("service_tier", "default"),
                "token_type": row["token_type"],
                "price_per_1m_tokens": str(row["price_per_1m_tokens"]),
                "effective_start_date": row["effective_start_date"],
                "effective_end_date": row.get("effective_end_date"),
                "pricing_version": row["pricing_version"],
            },
        )
        seeded += 1
    return seeded


def execute(sql, params=None):
    return rds.execute_statement(
        resourceArn=DB_CLUSTER_ARN,
        secretArn=DB_SECRET_ARN,
        database=DB_NAME,
        sql=sql,
        parameters=[
            {"name": key, "value": data_api_value(value)}
            for key, value in (params or {}).items()
        ],
    )


def data_api_value(value):
    if value is None:
        return {"isNull": True}
    if isinstance(value, bool):
        return {"booleanValue": value}
    if isinstance(value, int):
        return {"longValue": value}
    if isinstance(value, float):
        return {"doubleValue": value}
    return {"stringValue": str(value)}

