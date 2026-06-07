import hashlib
import os
import time
from datetime import date, datetime, timedelta, timezone

import boto3


ATHENA_DATABASE = os.environ["ATHENA_DATABASE"]
ATHENA_TABLE = os.environ["ATHENA_TABLE"]
ATHENA_WORKGROUP = os.environ["ATHENA_WORKGROUP"]
DB_CLUSTER_ARN = os.environ["DB_CLUSTER_ARN"]
DB_NAME = os.environ["DB_NAME"]
DB_SECRET_ARN = os.environ["DB_SECRET_ARN"]
ENVIRONMENT = os.environ["ENVIRONMENT"]
METRIC_NAMESPACE = os.environ["METRIC_NAMESPACE"]
SERVICE_PROVIDER = os.environ.get("SERVICE_PROVIDER", "aws_bedrock")

athena = boto3.client("athena")
cloudwatch = boto3.client("cloudwatch")
rds = boto3.client("rds-data")


def handler(event, context):
    target_date = date.fromisoformat(event["date"]) if "date" in event else date.today() - timedelta(days=1)

    internal_cost = query_internal_cost(target_date)
    billed_cost = query_billed_cost(target_date)
    variance = internal_cost - billed_cost
    variance_percent = (variance / billed_cost * 100) if billed_cost else None

    run_id = "recon_" + hashlib.sha256(f"{target_date}:{ENVIRONMENT}".encode("utf-8")).hexdigest()[:24]
    execute(
        """
        INSERT INTO cost_reconciliation_runs (
          run_id,
          reconciliation_date,
          provider,
          environment,
          internal_cost_usd,
          billed_cost_usd,
          variance_usd,
          variance_percent
        )
        VALUES (
          :run_id,
          CAST(:reconciliation_date AS date),
          :provider,
          :environment,
          CAST(:internal_cost_usd AS numeric),
          CAST(:billed_cost_usd AS numeric),
          CAST(:variance_usd AS numeric),
          CAST(:variance_percent AS numeric)
        )
        ON CONFLICT (run_id)
        DO UPDATE SET
          internal_cost_usd = EXCLUDED.internal_cost_usd,
          billed_cost_usd = EXCLUDED.billed_cost_usd,
          variance_usd = EXCLUDED.variance_usd,
          variance_percent = EXCLUDED.variance_percent,
          created_at = now()
        """,
        {
            "run_id": run_id,
            "reconciliation_date": target_date.isoformat(),
            "provider": SERVICE_PROVIDER,
            "environment": ENVIRONMENT,
            "internal_cost_usd": str(internal_cost),
            "billed_cost_usd": str(billed_cost),
            "variance_usd": str(variance),
            "variance_percent": None if variance_percent is None else str(variance_percent),
        },
    )

    cloudwatch.put_metric_data(
        Namespace=METRIC_NAMESPACE,
        MetricData=[
            {
                "MetricName": "BillingVarianceUSD",
                "Dimensions": [{"Name": "Environment", "Value": ENVIRONMENT}],
                "Timestamp": datetime.now(timezone.utc),
                "Value": float(variance),
                "Unit": "None",
                "StorageResolution": 60,
            }
        ],
    )

    return {
        "date": target_date.isoformat(),
        "internal_cost_usd": internal_cost,
        "billed_cost_usd": billed_cost,
        "variance_usd": variance,
        "variance_percent": variance_percent,
    }


def query_internal_cost(target_date):
    response = execute(
        """
        SELECT COALESCE(SUM(calculated_cost_usd), 0)
        FROM ai_cost_events
        WHERE provider = :provider
          AND environment = :environment
          AND invocation_timestamp >= CAST(:start_time AS timestamptz)
          AND invocation_timestamp < CAST(:end_time AS timestamptz)
        """,
        {
            "provider": SERVICE_PROVIDER,
            "environment": ENVIRONMENT,
            "start_time": f"{target_date.isoformat()}T00:00:00+00:00",
            "end_time": f"{(target_date + timedelta(days=1)).isoformat()}T00:00:00+00:00",
        },
    )
    return float(field_value(response["records"][0][0]))


def query_billed_cost(target_date):
    sql = f"""
    SELECT COALESCE(SUM(CAST(line_item_unblended_cost AS DOUBLE)), 0)
    FROM {ATHENA_DATABASE}.{ATHENA_TABLE}
    WHERE line_item_product_code = 'AmazonBedrock'
      AND from_iso8601_timestamp(substr(identity_time_interval, 1, 20)) >= TIMESTAMP '{target_date.isoformat()} 00:00:00'
      AND from_iso8601_timestamp(substr(identity_time_interval, 1, 20)) < TIMESTAMP '{(target_date + timedelta(days=1)).isoformat()} 00:00:00'
    """
    query_id = athena.start_query_execution(
        QueryString=sql,
        QueryExecutionContext={"Database": ATHENA_DATABASE},
        WorkGroup=ATHENA_WORKGROUP,
    )["QueryExecutionId"]

    wait_for_query(query_id)
    results = athena.get_query_results(QueryExecutionId=query_id, MaxResults=2)
    rows = results.get("ResultSet", {}).get("Rows", [])
    if len(rows) < 2:
        return 0.0
    value = rows[1]["Data"][0].get("VarCharValue", "0")
    return float(value)


def wait_for_query(query_id):
    while True:
        execution = athena.get_query_execution(QueryExecutionId=query_id)["QueryExecution"]
        state = execution["Status"]["State"]
        if state == "SUCCEEDED":
            return
        if state in {"FAILED", "CANCELLED"}:
            reason = execution["Status"].get("StateChangeReason", "unknown")
            raise RuntimeError(f"Athena query {query_id} {state}: {reason}")
        time.sleep(2)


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


def field_value(field):
    if "isNull" in field and field["isNull"]:
        return None
    for key in ("stringValue", "longValue", "doubleValue", "booleanValue"):
        if key in field:
            return field[key]
    return None

