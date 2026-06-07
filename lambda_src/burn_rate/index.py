import os
from datetime import datetime, timedelta, timezone

import boto3


ENVIRONMENT = os.environ["ENVIRONMENT"]
METRIC_NAMESPACE = os.environ["METRIC_NAMESPACE"]
COLD_START_SPIKE_MIN_SPEND_USD = float(os.environ.get("COLD_START_SPIKE_MIN_SPEND_USD", "1"))
COLD_START_SPIKE_RATIO_VALUE = float(os.environ.get("COLD_START_SPIKE_RATIO_VALUE", "5"))

cloudwatch = boto3.client("cloudwatch")


def handler(event, context):
    end = datetime.now(timezone.utc).replace(second=0, microsecond=0)
    start = end - timedelta(minutes=125)

    response = cloudwatch.get_metric_data(
        StartTime=start,
        EndTime=end,
        ScanBy="TimestampAscending",
        MetricDataQueries=[
            {
                "Id": "spend",
                "MetricStat": {
                    "Metric": {
                        "Namespace": METRIC_NAMESPACE,
                        "MetricName": "EstimatedCostUSD",
                        "Dimensions": [
                            {"Name": "Environment", "Value": ENVIRONMENT},
                        ],
                    },
                    "Period": 300,
                    "Stat": "Sum",
                },
                "ReturnData": True,
            }
        ],
    )

    values = response.get("MetricDataResults", [{}])[0].get("Values", [])
    current = float(values[-1]) if values else 0.0
    history = [float(value) for value in values[-21:-1] or values[-20:]]
    ma20 = sum(history) / len(history) if history else 0.0
    if ma20 > 0:
        spike_ratio = current / ma20
    elif current >= COLD_START_SPIKE_MIN_SPEND_USD:
        spike_ratio = COLD_START_SPIKE_RATIO_VALUE
    else:
        spike_ratio = 0.0
    projected_daily = ma20 * 288 if ma20 > 0 else current * 288

    now = datetime.now(timezone.utc)
    dimensions = [{"Name": "Environment", "Value": ENVIRONMENT}]

    cloudwatch.put_metric_data(
        Namespace=METRIC_NAMESPACE,
        MetricData=[
            metric("EstimatedCostMA20USD", ma20, "None", now, dimensions),
            metric("CostSpikeRatio", spike_ratio, "None", now, dimensions),
            metric("ProjectedDailySpendUSD", projected_daily, "None", now, dimensions),
        ],
    )

    return {
        "current_5m_spend": current,
        "ma20": ma20,
        "spike_ratio": spike_ratio,
        "projected_daily_spend": projected_daily,
    }


def metric(name, value, unit, timestamp, dimensions):
    return {
        "MetricName": name,
        "Dimensions": dimensions,
        "Timestamp": timestamp,
        "Value": float(value),
        "Unit": unit,
        "StorageResolution": 60,
    }
