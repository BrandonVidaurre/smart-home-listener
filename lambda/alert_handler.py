"""Smart Home Listener — Phase 2 alert Lambda.

Triggered by the IoT rule on shl/<device>/alerts.
Expected message: {"sound": "bark", "confidence": 0.92}  (the rule adds "device")
"""
import json
import os

import boto3

sns = boto3.client("sns")


def handler(event, context):
    print("Alert received:", json.dumps(event))

    device = event.get("device", "unknown device")
    sound = event.get("sound", "unknown sound")
    confidence = event.get("confidence")

    message = f"{device} heard: {sound}"
    if isinstance(confidence, (int, float)):
        message += f" ({confidence:.0%} confident)"

    sns.publish(
        TopicArn=os.environ["TOPIC_ARN"],
        Subject=f"Smart Home Listener: {sound}"[:100],
        Message=message,
    )
    return {"ok": True, "message": message}
