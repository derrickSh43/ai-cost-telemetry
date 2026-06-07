import json
import os

import boto3


FAILURE_BUCKET = os.environ["FAILURE_BUCKET"]
FAILURE_PREFIX = os.environ["FAILURE_PREFIX"].strip("/")
PARSER_NAME = os.environ["PARSER_NAME"]

lambda_client = boto3.client("lambda")
s3 = boto3.client("s3")


def handler(event, context):
    prefix = event.get("prefix", FAILURE_PREFIX).strip("/")
    limit = int(event.get("limit", 100))
    publish_metrics = bool(event.get("publish_metrics", False))

    objects = list_failure_objects(prefix, limit)
    replay_events = []
    log_group = "replay"
    log_stream = "replay"

    for obj in objects:
        failure = read_failure(obj["Key"])
        log_group = failure.get("log_group") or log_group
        log_stream = failure.get("log_stream") or log_stream
        log_event = failure.get("log_event")
        if log_event:
            replay_events.append(log_event)

    if not replay_events:
        return {"objects_read": len(objects), "events_replayed": 0}

    response = lambda_client.invoke(
        FunctionName=PARSER_NAME,
        InvocationType="RequestResponse",
        Payload=json.dumps(
            {
                "replay_log_events": replay_events,
                "log_group": log_group,
                "log_stream": log_stream,
                "publish_metrics": publish_metrics,
            }
        ).encode("utf-8"),
    )

    payload = json.loads(response["Payload"].read().decode("utf-8"))
    if "FunctionError" in response:
        raise RuntimeError(payload)

    return {
        "objects_read": len(objects),
        "events_replayed": len(replay_events),
        "parser_response": payload,
    }


def list_failure_objects(prefix, limit):
    paginator = s3.get_paginator("list_objects_v2")
    objects = []
    for page in paginator.paginate(Bucket=FAILURE_BUCKET, Prefix=prefix):
        objects.extend(page.get("Contents", []))
        if len(objects) >= limit:
            return objects[:limit]
    return objects


def read_failure(key):
    response = s3.get_object(Bucket=FAILURE_BUCKET, Key=key)
    return json.loads(response["Body"].read().decode("utf-8"))

