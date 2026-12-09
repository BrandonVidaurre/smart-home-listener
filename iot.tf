# Smart Home Listener — Phase 1a: IoT Core

data "aws_caller_identity" "me" {}
data "aws_region" "here" {}

locals {
  thing_name = "esp32-01"
  iot_arn    = "arn:aws:iot:${data.aws_region.here.name}:${data.aws_caller_identity.me.account_id}"
}

data "aws_iot_endpoint" "ats" {
  endpoint_type = "iot:Data-ATS"
}

# --- Device identity ---------------------------------------------------------

resource "aws_iot_thing" "esp32" {
  name = local.thing_name
}

resource "aws_iot_certificate" "esp32" {
  active = true
}

# Least privilege: connect only as itself, use only its own topics
resource "aws_iot_policy" "device" {
  name = "shl-device-policy"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "iot:Connect"
        Resource = "${local.iot_arn}:client/${local.thing_name}"
      },
      {
        Effect   = "Allow"
        Action   = ["iot:Publish", "iot:Receive"]
        Resource = "${local.iot_arn}:topic/shl/${local.thing_name}/*"
      },
      {
        Effect   = "Allow"
        Action   = "iot:Subscribe"
        Resource = "${local.iot_arn}:topicfilter/shl/${local.thing_name}/*"
      }
    ]
  })
}

resource "aws_iot_policy_attachment" "device" {
  policy = aws_iot_policy.device.name
  target = aws_iot_certificate.esp32.arn
}

resource "aws_iot_thing_principal_attachment" "device" {
  thing     = aws_iot_thing.esp32.name
  principal = aws_iot_certificate.esp32.arn
}

# --- Rule: clips on MQTT -> S3 ----------------------------------------------

data "aws_iam_policy_document" "iot_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["iot.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "iot_rule" {
  name               = "shl-iot-rule-role"
  assume_role_policy = data.aws_iam_policy_document.iot_assume.json
}

resource "aws_iam_role_policy" "iot_rule_s3" {
  name = "put-clips"
  role = aws_iam_role.iot_rule.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "s3:PutObject"
      Resource = "${aws_s3_bucket.clips.arn}/raw/*"
    }]
  })
}

resource "aws_iot_topic_rule" "clips_to_s3" {
  name        = "shl_clips_to_s3"
  enabled     = true
  sql         = "SELECT * FROM 'shl/+/clips'"
  sql_version = "2016-03-23"

  s3 {
    bucket_name = aws_s3_bucket.clips.id
    key         = "raw/$${topic(2)}/$${timestamp()}.wav"
    role_arn    = aws_iam_role.iot_rule.arn
  }
}

# --- Cost guardrail from the blueprint: delete raw clips after 30 days -------

resource "aws_s3_bucket_lifecycle_configuration" "clips" {
  bucket = aws_s3_bucket.clips.id
  rule {
    id     = "expire-raw"
    status = "Enabled"
    filter { prefix = "raw/" }
    expiration { days = 30 }
  }
}

# --- Outputs -----------------------------------------------------------------

output "iot_endpoint" {
  value = data.aws_iot_endpoint.ats.endpoint_address
}

output "certificate_pem" {
  value     = aws_iot_certificate.esp32.certificate_pem
  sensitive = true
}

output "private_key" {
  value     = aws_iot_certificate.esp32.private_key
  sensitive = true
}