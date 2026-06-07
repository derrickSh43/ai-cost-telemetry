import hashlib
import json
import os
import re
from datetime import datetime, timezone
from decimal import Decimal, InvalidOperation

import boto3
from botocore.exceptions import ClientError


BEDROCK_REGION = os.environ["BEDROCK_REGION"]
DB_CLUSTER_ARN = os.environ["DB_CLUSTER_ARN"]
DB_NAME = os.environ["DB_NAME"]
DB_SECRET_ARN = os.environ["DB_SECRET_ARN"]
ENVIRONMENT = os.environ["ENVIRONMENT"]
MAX_PRODUCTS_PER_SERVICE = int(os.environ.get("MAX_PRODUCTS_PER_SERVICE", "5000"))
METRIC_NAMESPACE = os.environ["METRIC_NAMESPACE"]
PRICING_API_REGION = os.environ["PRICING_API_REGION"]
PRICING_SYNC_BUCKET = os.environ["PRICING_SYNC_BUCKET"]
PRICING_SYNC_PREFIX = os.environ["PRICING_SYNC_PREFIX"].strip("/")
SERVICE_CODES = json.loads(os.environ["SERVICE_CODES"])
SERVICE_PROVIDER = os.environ.get("SERVICE_PROVIDER", "aws_bedrock")

bedrock = boto3.client("bedrock", region_name=BEDROCK_REGION)
cloudwatch = boto3.client("cloudwatch")
pricing = boto3.client("pricing", region_name=PRICING_API_REGION)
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
    ensure_schema()

    now = datetime.now(timezone.utc)
    model_map = load_bedrock_model_map()
    raw_products = []
    extracted_rows = []
    skipped = 0

    for service_code in event.get("service_codes", SERVICE_CODES):
        products = get_products(service_code)
        raw_products.extend(products)
        for product in products:
            rows = extract_pricing_rows(product, service_code, model_map, now)
            if rows:
                extracted_rows.extend(rows)
            else:
                skipped += 1

    raw_s3_uri, normalized_s3_uri = write_snapshots(now, raw_products, extracted_rows)
    changed = append_changed_rows(extracted_rows)
    run_id = "pricing_sync_" + hashlib.sha256(f"{now.isoformat()}:{raw_s3_uri}".encode("utf-8")).hexdigest()[:24]

    execute(
        """
        INSERT INTO pricing_sync_runs (
          run_id,
          source,
          status,
          extracted_rows,
          changed_rows,
          skipped_rows,
          raw_snapshot_s3_uri,
          normalized_snapshot_s3_uri
        )
        VALUES (
          :run_id,
          :source,
          :status,
          :extracted_rows,
          :changed_rows,
          :skipped_rows,
          :raw_snapshot_s3_uri,
          :normalized_snapshot_s3_uri
        )
        ON CONFLICT (run_id) DO NOTHING
        """,
        {
            "run_id": run_id,
            "source": "aws-price-list-api",
            "status": "complete",
            "extracted_rows": len(extracted_rows),
            "changed_rows": changed,
            "skipped_rows": skipped,
            "raw_snapshot_s3_uri": raw_s3_uri,
            "normalized_snapshot_s3_uri": normalized_s3_uri,
        },
    )

    publish_metrics(len(extracted_rows), changed, skipped)

    return {
        "raw_products": len(raw_products),
        "extracted_rows": len(extracted_rows),
        "changed_rows": changed,
        "skipped_rows": skipped,
        "raw_snapshot_s3_uri": raw_s3_uri,
        "normalized_snapshot_s3_uri": normalized_s3_uri,
    }


def ensure_schema():
    for sql in SCHEMA_STATEMENTS:
        execute(sql)


def load_bedrock_model_map():
    summaries = bedrock.list_foundation_models().get("modelSummaries", [])
    mapping = {}
    for summary in summaries:
        model_id = summary.get("modelId")
        if not model_id:
            continue
        candidates = [
            model_id,
            summary.get("modelName"),
            f"{summary.get('providerName', '')} {summary.get('modelName', '')}",
        ]
        for candidate in candidates:
            if candidate:
                mapping[normalize(candidate)] = model_id
    return mapping


def get_products(service_code):
    products = []
    try:
        paginator = pricing.get_paginator("get_products")
        for page in paginator.paginate(
            ServiceCode=service_code,
            PaginationConfig={"PageSize": 100},
        ):
            for product_json in page.get("PriceList", []):
                products.append(json.loads(product_json))
                if len(products) >= MAX_PRODUCTS_PER_SERVICE:
                    return products
    except ClientError as exc:
        if exc.response.get("Error", {}).get("Code") in {
            "InvalidParameterException",
            "NotFoundException",
        }:
            return products
        raise
    return products


def extract_pricing_rows(price_item, service_code, model_map, now):
    product = price_item.get("product", {})
    attrs = product.get("attributes", {})
    model_id = infer_model_id(product, attrs, model_map)
    if not model_id:
        return []

    region = attrs.get("regionCode") or "*"
    rows = []
    terms = price_item.get("terms", {}).get("OnDemand", {})

    for term in terms.values():
        effective_date = term.get("effectiveDate") or now.isoformat()
        for dimension in term.get("priceDimensions", {}).values():
            token_type = infer_token_type(dimension, attrs)
            if not token_type:
                continue

            price = usd_price(dimension)
            if price is None:
                continue

            price_per_1m = to_price_per_1m(price, dimension)
            if price_per_1m is None:
                continue

            row = {
                "provider": SERVICE_PROVIDER,
                "model_id": model_id,
                "region": region,
                "service_tier": infer_service_tier(dimension, attrs),
                "token_type": token_type,
                "price_per_1m_tokens": str(price_per_1m),
                "effective_start_date": effective_date,
                "effective_end_date": None,
                "pricing_version": pricing_version(service_code, now, price_item, dimension, price_per_1m),
                "source_service_code": service_code,
                "source_sku": product.get("sku"),
            }
            rows.append(row)

    return rows


def infer_model_id(product, attrs, model_map):
    for key in ("modelId", "modelID", "model_id", "bedrockModelId"):
        value = attrs.get(key)
        if value and ("." in value or ":" in value):
            return value

    searchable = " ".join(
        str(value)
        for key, value in attrs.items()
        if "model" in key.lower() or key.lower() in {"usagetype", "operation", "groupdescription"}
    )
    searchable = f"{searchable} {product.get('sku', '')}"
    normalized_search = normalize(searchable)

    for normalized, model_id in model_map.items():
        if normalized and normalized in normalized_search:
            return model_id

    return None


def infer_token_type(dimension, attrs):
    text = normalize_words(f"{dimension.get('description', '')} {dimension.get('unit', '')} {json.dumps(attrs)}")

    if "cache write" in text or "write cache" in text or "cache creation" in text:
        return "cache_write"
    if "cache read" in text or "read cache" in text:
        return "cache_read"
    if "output token" in text or "output tokens" in text or "output text" in text:
        return "output"
    if "input token" in text or "input tokens" in text or "input text" in text:
        return "input"
    return None


def infer_service_tier(dimension, attrs):
    text = normalize_words(f"{dimension.get('description', '')} {json.dumps(attrs)}")
    if "priority" in text:
        return "priority"
    if "flex" in text:
        return "flex"
    if "batch" in text:
        return "batch"
    return "default"


def usd_price(dimension):
    value = dimension.get("pricePerUnit", {}).get("USD")
    if value is None:
        return None
    try:
        return Decimal(str(value))
    except InvalidOperation:
        return None


def to_price_per_1m(price, dimension):
    text = normalize_words(f"{dimension.get('description', '')} {dimension.get('unit', '')}")
    unit = normalize_words(str(dimension.get("unit", "")))

    if "1m" in text or "1 m" in text or "million" in text or "1000000" in text or "1 000 000" in text:
        return price
    if "1k" in text or "1 k" in text or "1000" in text or "1 000" in text:
        return price * Decimal("1000")
    if unit in {"token", "tokens"}:
        return price * Decimal("1000000")
    return None


def append_changed_rows(rows):
    changed = 0
    for row in rows:
        latest = latest_price(row)
        if latest is not None and Decimal(str(latest)) == Decimal(str(row["price_per_1m_tokens"])):
            continue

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
            ON CONFLICT DO NOTHING
            """,
            {
                "provider": row["provider"],
                "model_id": row["model_id"],
                "region": row["region"],
                "service_tier": row["service_tier"],
                "token_type": row["token_type"],
                "price_per_1m_tokens": row["price_per_1m_tokens"],
                "effective_start_date": row["effective_start_date"],
                "effective_end_date": row["effective_end_date"],
                "pricing_version": row["pricing_version"],
            },
        )
        changed += 1
    return changed


def latest_price(row):
    response = execute(
        """
        SELECT price_per_1m_tokens
        FROM model_pricing
        WHERE provider = :provider
          AND model_id = :model_id
          AND region = :region
          AND service_tier = :service_tier
          AND token_type = :token_type
        ORDER BY effective_start_date DESC
        LIMIT 1
        """,
        {
            "provider": row["provider"],
            "model_id": row["model_id"],
            "region": row["region"],
            "service_tier": row["service_tier"],
            "token_type": row["token_type"],
        },
    )
    records = response.get("records", [])
    if not records:
        return None
    return field_value(records[0][0])


def write_snapshots(now, raw_products, rows):
    timestamp = now.strftime("%Y%m%dT%H%M%SZ")
    raw_hash = hashlib.sha256(json.dumps(raw_products, sort_keys=True).encode("utf-8")).hexdigest()[:16]
    raw_key = f"{PRICING_SYNC_PREFIX}/raw/year={now.year:04d}/month={now.month:02d}/day={now.day:02d}/{timestamp}-{raw_hash}.json"
    normalized_key = f"{PRICING_SYNC_PREFIX}/normalized/year={now.year:04d}/month={now.month:02d}/day={now.day:02d}/{timestamp}-{raw_hash}.json"

    s3.put_object(
        Bucket=PRICING_SYNC_BUCKET,
        Key=raw_key,
        Body=json.dumps(raw_products, separators=(",", ":"), default=str).encode("utf-8"),
        ContentType="application/json",
    )
    s3.put_object(
        Bucket=PRICING_SYNC_BUCKET,
        Key=normalized_key,
        Body=json.dumps(rows, separators=(",", ":"), default=str).encode("utf-8"),
        ContentType="application/json",
    )

    return (
        f"s3://{PRICING_SYNC_BUCKET}/{raw_key}",
        f"s3://{PRICING_SYNC_BUCKET}/{normalized_key}",
    )


def pricing_version(service_code, now, price_item, dimension, price_per_1m):
    source = (
        f"{service_code}:"
        f"{price_item.get('product', {}).get('sku', '')}:"
        f"{dimension.get('rateCode', '')}:"
        f"{price_per_1m}:"
        f"{now.date().isoformat()}"
    )
    suffix = hashlib.sha256(source.encode("utf-8")).hexdigest()[:8]
    return f"aws-price-list-{now.strftime('%Y-%m-%d')}-{suffix}"


def publish_metrics(extracted, changed, skipped):
    now = datetime.now(timezone.utc)
    dimensions = [{"Name": "Environment", "Value": ENVIRONMENT}]
    cloudwatch.put_metric_data(
        Namespace=METRIC_NAMESPACE,
        MetricData=[
            metric("PricingRowsExtracted", extracted, now, dimensions),
            metric("PricingRowsChanged", changed, now, dimensions),
            metric("PricingRowsSkipped", skipped, now, dimensions),
        ],
    )


def metric(name, value, timestamp, dimensions):
    return {
        "MetricName": name,
        "Dimensions": dimensions,
        "Timestamp": timestamp,
        "Value": float(value),
        "Unit": "Count",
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


def normalize(value):
    return re.sub(r"[^a-z0-9]+", "", str(value).lower())


def normalize_words(value):
    return re.sub(r"[^a-z0-9]+", " ", str(value).lower()).strip()
