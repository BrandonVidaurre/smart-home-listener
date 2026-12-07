import json
import logging

logger = logging.getLogger()
logger.setLevel(logging.INFO)


def lambda_handler(event, context):
    """Phase 0: log every file that lands in the clips bucket."""
    for record in event.get("Records", []):
        bucket = record["s3"]["bucket"]["name"]
        key = record["s3"]["object"]["key"]
        size = record["s3"]["object"].get("size", 0)
        logger.info(json.dumps({"msg": "new clip", "bucket": bucket, "key": key, "bytes": size}))

    return {"statusCode": 200}
