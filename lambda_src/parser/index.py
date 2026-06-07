import base64
import gzip
import hashlib
import json
import os
import traceback
from datetime import datetime, timezone

import boto3


DB_CLUSTER_ARN = os.environ["DB_CLUSTER_ARN"]
DB_NAME = os.environ["DB_NAME"]
DB_SECRET_ARN = os.environ["DB_SECRET_ARN"]
ENVIRONMENT = os.environ["ENVIRONMENT"]
FAILURE_PREFIX = os.environ["FAILURE_PREFIX"].strip("/")
METRIC_NAMESPACE = os.environ["METRIC_NAMESPACE"]
NORMALIZED_PREFIX = os.environ["NORMALIZED_PREFIX"].strip("/")
RAW_ARCHIVE_BUCKET = os.environ["RAW_ARCHIVE_BUCKET"]
SERVICE_PROVIDER = os.environ.get("SERVICE_PROVIDER", "aws_bedrock")

rds = boto3.client("rds-data")
cloudwatch = boto3.client("cloudwatch")
s3 = boto3.client("s3")


def handler(event, context):
    if event.get("replay_log_events"):
        return process_replay_event(event)

    payload = decode_cloudwatch_logs_payload(event)
    if payload.get("messageType") != "DATA_MESSAGE":
        return {"processed": 0, "message_type": payload.get("messageType")}

    processed = 0
    failures = []
    metric_buffer = []

    for log_event in payload.get("logEvents", []):
        try:
            process_log_event(log_event, payload, metric_buffer=metric_buffer)
            processed += 1
        except Exception as exc:
            failures.append(str(exc))
            archive_failure(log_event, payload, exc)
            append_simple_metric(metric_buffer, "ParserErrorCount", 1)

    flush_metric_data(metric_buffer)

    # Return success for partial failures. CloudWatch Logs retries whole batches,
    # which can duplicate custom metric samples for events already processed.
    return {"processed": processed, "failed": len(failures)}


def process_replay_event(event):
    payload = {
        "logGroup": event.get("log_group", "replay"),
        "logStream": event.get("log_stream", "replay"),
    }
    publish_metrics = bool(event.get("publish_metrics", False))
    processed = 0
    failures = []
    metric_buffer = []

    for log_event in event["replay_log_events"]:
        try:
            process_log_event(
                log_event,
                payload,
                publish_metrics=publish_metrics,
                metric_buffer=metric_buffer,
            )
            processed += 1
        except Exception as exc:
            failures.append(str(exc))
            archive_failure(log_event, payload, exc)
            if publish_metrics:
                append_simple_metric(metric_buffer, "ParserErrorCount", 1)

    flush_metric_data(metric_buffer)

    return {"processed": processed, "failed": len(failures), "replay": True}


def decode_cloudwatch_logs_payload(event):
    compressed = base64.b64decode(event["awslogs"]["data"])
    return json.loads(gzip.decompress(compressed).decode("utf-8"))


def process_log_event(log_event, payload, publish_metrics=True, metric_buffer=None):
    record = json.loads(log_event["message"])
    timestamp = parse_timestamp(record.get("timestamp")) or datetime.fromtimestamp(
        log_event["timestamp"] / 1000,
        tz=timezone.utc,
    )

    request_id = record.get("requestId") or log_event["id"]
    model_id = record.get("modelId", "unknown")
    region = record.get("region") or os.environ.get("AWS_REGION", "unknown")
    operation = record.get("operation")
    metadata = record.get("requestMetadata") or {}

    input_tokens = int_value(
        first_present(
            nested(record, "input", "inputTokenCount"),
            nested(record, "input", "inputTokens"),
            nested(record, "usage", "inputTokens"),
            nested(record, "usage", "inputTokenCount"),
        )
    )
    output_tokens = int_value(
        first_present(
            nested(record, "output", "outputTokenCount"),
            nested(record, "output", "outputTokens"),
            nested(record, "usage", "outputTokens"),
            nested(record, "usage", "outputTokenCount"),
        )
    )
    cache_read_tokens = int_value(
        first_present(
            nested(record, "usage", "cacheReadInputTokens"),
            nested(record, "usage", "cacheReadTokenCount"),
            nested(record, "input", "cacheReadTokenCount"),
            nested(record, "input", "cacheReadInputTokenCount"),
        )
    )
    cache_write_tokens = int_value(
        first_present(
            nested(record, "usage", "cacheWriteInputTokens"),
            nested(record, "usage", "cacheWriteTokenCount"),
            nested(record, "input", "cacheWriteTokenCount"),
            nested(record, "input", "cacheWriteInputTokenCount"),
        )
    )

    service_tier = str(
        first_present(
            metadata.get("service_tier"),
            metadata.get("serviceTier"),
            nested(record, "request", "serviceTier"),
            "default",
        )
    )

    rates = lookup_pricing(model_id, region, timestamp, service_tier)
    calculated_cost_usd = (
        input_tokens / 1_000_000 * rates.get("input", 0)
        + output_tokens / 1_000_000 * rates.get("output", 0)
        + cache_read_tokens / 1_000_000 * rates.get("cache_read", 0)
        + cache_write_tokens / 1_000_000 * rates.get("cache_write", 0)
    )

    pricing_found = pricing_is_complete(
        rates,
        input_tokens,
        output_tokens,
        cache_read_tokens,
        cache_write_tokens,
    )
    if not pricing_found and publish_metrics:
        append_simple_metric(metric_buffer, "PricingLookupMissCount", 1)

    event_id = "cost_evt_" + hashlib.sha256(request_id.encode("utf-8")).hexdigest()[:32]
    normalized = {
        "event_id": event_id,
        "source_request_id": request_id,
        "timestamp": timestamp.isoformat(),
        "provider": SERVICE_PROVIDER,
        "model_id": model_id,
        "region": region,
        "operation": operation,
        "workflow_id": string_or_none(metadata.get("workflow_id") or metadata.get("workflow")),
        "team": string_or_none(metadata.get("team")),
        "environment": string_or_none(metadata.get("environment") or ENVIRONMENT),
        "agent_run_id": string_or_none(metadata.get("agent_run_id")),
        "input_tokens": input_tokens,
        "output_tokens": output_tokens,
        "cache_read_tokens": cache_read_tokens,
        "cache_write_tokens": cache_write_tokens,
        "input_rate_per_1m": rates.get("input"),
        "output_rate_per_1m": rates.get("output"),
        "cache_read_rate_per_1m": rates.get("cache_read"),
        "cache_write_rate_per_1m": rates.get("cache_write"),
        "calculated_cost_usd": calculated_cost_usd,
        "pricing_version": rates.get("pricing_version"),
        "pricing_found": pricing_found,
        "raw_log_group": payload.get("logGroup"),
        "raw_log_stream": payload.get("logStream"),
        "raw_log_event_id": log_event.get("id"),
    }

    normalized_s3_uri = write_normalized_event(timestamp, event_id, normalized)
    normalized["normalized_s3_uri"] = normalized_s3_uri
    write_ledger_event(normalized)
    if publish_metrics:
        append_usage_metrics(metric_buffer, normalized, timestamp)


def lookup_pricing(model_id, region, timestamp, service_tier):
    for candidate_region in [region, "*"]:
        response = execute(
            """
            SELECT DISTINCT ON (token_type)
              token_type,
              price_per_1m_tokens,
              pricing_version
            FROM model_pricing
            WHERE provider = :provider
              AND model_id = :model_id
              AND region = :region
              AND service_tier = :service_tier
              AND effective_start_date <= CAST(:invocation_timestamp AS timestamptz)
              AND (
                effective_end_date IS NULL
                OR effective_end_date > CAST(:invocation_timestamp AS timestamptz)
              )
            ORDER BY token_type, effective_start_date DESC
            """,
            {
                "provider": SERVICE_PROVIDER,
                "model_id": model_id,
                "region": candidate_region,
                "service_tier": service_tier,
                "invocation_timestamp": timestamp.isoformat(),
            },
        )

        rates = {}
        for record in response.get("records", []):
            token_type = field_value(record[0])
            rates[token_type] = float(field_value(record[1]))
            rates["pricing_version"] = field_value(record[2])
        if rates:
            return rates

    return {}


def pricing_is_complete(rates, input_tokens, output_tokens, cache_read_tokens, cache_write_tokens):
    required = []
    if input_tokens:
        required.append("input")
    if output_tokens:
        required.append("output")
    if cache_read_tokens:
        required.append("cache_read")
    if cache_write_tokens:
        required.append("cache_write")
    if not required:
        return True
    return all(token_type in rates for token_type in required)


def write_ledger_event(event):
    execute(
        """
        INSERT INTO ai_cost_events (
          event_id,
          source_request_id,
          invocation_timestamp,
          provider,
          model_id,
          region,
          operation,
          workflow_id,
          team,
          environment,
          agent_run_id,
          input_tokens,
          output_tokens,
          cache_read_tokens,
          cache_write_tokens,
          input_rate_per_1m,
          output_rate_per_1m,
          cache_read_rate_per_1m,
          cache_write_rate_per_1m,
          calculated_cost_usd,
          pricing_version,
          pricing_found,
          raw_log_group,
          raw_log_stream,
          normalized_s3_uri,
          raw_log_event_id
        )
        VALUES (
          :event_id,
          :source_request_id,
          CAST(:invocation_timestamp AS timestamptz),
          :provider,
          :model_id,
          :region,
          :operation,
          :workflow_id,
          :team,
          :environment,
          :agent_run_id,
          :input_tokens,
          :output_tokens,
          :cache_read_tokens,
          :cache_write_tokens,
          CAST(:input_rate_per_1m AS numeric),
          CAST(:output_rate_per_1m AS numeric),
          CAST(:cache_read_rate_per_1m AS numeric),
          CAST(:cache_write_rate_per_1m AS numeric),
          CAST(:calculated_cost_usd AS numeric),
          :pricing_version,
          :pricing_found,
          :raw_log_group,
          :raw_log_stream,
          :normalized_s3_uri,
          :raw_log_event_id
        )
        ON CONFLICT (source_request_id)
        DO UPDATE SET
          ingested_at = now(),
          calculated_cost_usd = EXCLUDED.calculated_cost_usd,
          pricing_version = EXCLUDED.pricing_version,
          pricing_found = EXCLUDED.pricing_found,
          normalized_s3_uri = EXCLUDED.normalized_s3_uri,
          raw_log_event_id = EXCLUDED.raw_log_event_id
        """,
        {
            **event,
            "input_rate_per_1m": numeric_or_null(event.get("input_rate_per_1m")),
            "output_rate_per_1m": numeric_or_null(event.get("output_rate_per_1m")),
            "cache_read_rate_per_1m": numeric_or_null(event.get("cache_read_rate_per_1m")),
            "cache_write_rate_per_1m": numeric_or_null(event.get("cache_write_rate_per_1m")),
            "calculated_cost_usd": str(event["calculated_cost_usd"]),
            "invocation_timestamp": event["timestamp"],
            "raw_log_event_id": event.get("raw_log_event_id"),
        },
    )


def write_normalized_event(timestamp, event_id, event):
    key = (
        f"{NORMALIZED_PREFIX}/"
        f"year={timestamp.year:04d}/month={timestamp.month:02d}/day={timestamp.day:02d}/"
        f"{event_id}.json"
    )
    s3.put_object(
        Bucket=RAW_ARCHIVE_BUCKET,
        Key=key,
        Body=(json.dumps(event, separators=(",", ":"), default=str) + "\n").encode("utf-8"),
        ContentType="application/json",
    )
    return f"s3://{RAW_ARCHIVE_BUCKET}/{key}"


def archive_failure(log_event, payload, exc):
    now = datetime.now(timezone.utc)
    key = (
        f"{FAILURE_PREFIX}/"
        f"year={now.year:04d}/month={now.month:02d}/day={now.day:02d}/"
        f"{log_event.get('id', hashlib.sha256(str(log_event).encode()).hexdigest())}.json"
    )
    body = {
        "error": str(exc),
        "traceback": traceback.format_exc(),
        "log_group": payload.get("logGroup"),
        "log_stream": payload.get("logStream"),
        "log_event": log_event,
    }
    s3.put_object(
        Bucket=RAW_ARCHIVE_BUCKET,
        Key=key,
        Body=(json.dumps(body, default=str) + "\n").encode("utf-8"),
        ContentType="application/json",
    )


def append_usage_metrics(metric_buffer, event, timestamp):
    if metric_buffer is None:
        metric_buffer = []
    environment = safe_dim(event.get("environment") or ENVIRONMENT)
    model_id = safe_dim(event.get("model_id") or "unknown")
    workflow_id = safe_dim(event.get("workflow_id") or "unknown")

    rollup_dims = [{"Name": "Environment", "Value": environment}]
    metric_buffer.extend([
        metric("EstimatedCostUSD", event["calculated_cost_usd"], "None", timestamp, rollup_dims),
        metric("InputTokens", event["input_tokens"], "Count", timestamp, rollup_dims),
        metric("OutputTokens", event["output_tokens"], "Count", timestamp, rollup_dims),
        metric("CacheReadTokens", event["cache_read_tokens"], "Count", timestamp, rollup_dims),
        metric("CacheWriteTokens", event["cache_write_tokens"], "Count", timestamp, rollup_dims),
        metric("InvocationCount", 1, "Count", timestamp, rollup_dims),
        metric(
            "EstimatedCostUSD",
            event["calculated_cost_usd"],
            "None",
            timestamp,
            rollup_dims + [{"Name": "ModelId", "Value": model_id}],
        ),
        metric(
            "EstimatedCostUSD",
            event["calculated_cost_usd"],
            "None",
            timestamp,
            rollup_dims + [{"Name": "WorkflowId", "Value": workflow_id}],
        ),
    ])

    return metric_buffer


def append_simple_metric(metric_buffer, name, value):
    datum = metric(
        name,
        value,
        "Count",
        datetime.now(timezone.utc),
        [{"Name": "Environment", "Value": safe_dim(ENVIRONMENT)}],
    )
    if metric_buffer is None:
        flush_metric_data([datum])
        return
    metric_buffer.append(datum)


def flush_metric_data(metric_data):
    if not metric_data:
        return

    try:
        for chunk in chunks(metric_data, 1000):
            cloudwatch.put_metric_data(Namespace=METRIC_NAMESPACE, MetricData=chunk)
    except Exception as exc:
        print(f"metric publish failed without failing ingestion: {exc}")


def metric(name, value, unit, timestamp, dimensions):
    return {
        "MetricName": name,
        "Dimensions": dimensions,
        "Timestamp": timestamp,
        "Value": float(value or 0),
        "Unit": unit,
        "StorageResolution": 60,
    }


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


def parse_timestamp(value):
    if not value:
        return None
    return datetime.fromisoformat(value.replace("Z", "+00:00")).astimezone(timezone.utc)


def nested(value, *path):
    current = value
    for key in path:
        if not isinstance(current, dict) or key not in current:
            return None
        current = current[key]
    return current


def first_present(*values):
    for value in values:
        if value is not None:
            return value
    return None


def int_value(value):
    if value is None:
        return 0
    try:
        return int(value)
    except (TypeError, ValueError):
        return 0


def string_or_none(value):
    if value is None:
        return None
    value = str(value).strip()
    return value or None


def numeric_or_null(value):
    if value is None:
        return None
    return str(value)


def safe_dim(value):
    value = str(value or "unknown")
    return value[:255]


def chunks(values, size):
    for index in range(0, len(values), size):
        yield values[index : index + size]
