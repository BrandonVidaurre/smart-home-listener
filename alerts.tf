# Smart Home Listener — Phase 2: alerts
# Device publishes to shl/<device>/alerts  ->  IoT rule  ->  Lambda  ->  SNS  ->  your email

variable "alert_email" {
  description = "Email address that receives sound alerts"
  type        = string
}

# --- SNS topic + email subscription ----------------------------------------

resource "aws_sns_topic" "alerts" {
  name = "shl-alerts"
}

resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

# --- Lambda that turns an alert message into an SNS notification -------------

data "archive_file" "alert_lambda" {
  type        = "zip"
  source_file = "${path.module}/lambda/alert_handler.py"
  output_path = "${path.module}/alert_handler.zip"
}

resource "aws_iam_role" "alert_lambda" {
  name               = "shl-alert-lambda-role"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

resource "aws_iam_role_policy_attachment" "alert_lambda_logs" {
  role       = aws_iam_role.alert_lambda.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

# Least privilege: may publish to this one topic only
resource "aws_iam_role_policy" "alert_lambda_sns" {
  name = "publish-alerts"
  role = aws_iam_role.alert_lambda.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "sns:Publish"
      Resource = aws_sns_topic.alerts.arn
    }]
  })
}

resource "aws_cloudwatch_log_group" "alert_lambda" {
  name              = "/aws/lambda/shl-alert"
  retention_in_days = 14
}

resource "aws_lambda_function" "alert" {
  function_name    = "shl-alert"
  role             = aws_iam_role.alert_lambda.arn
  runtime          = "python3.12"
  handler          = "alert_handler.handler"
  filename         = data.archive_file.alert_lambda.output_path
  source_code_hash = data.archive_file.alert_lambda.output_base64sha256
  timeout          = 10

  environment {
    variables = {
      TOPIC_ARN = aws_sns_topic.alerts.arn
    }
  }

  depends_on = [aws_cloudwatch_log_group.alert_lambda]
}

# --- IoT rule: alerts topic -> Lambda ---------------------------------------

resource "aws_iot_topic_rule" "alerts_to_lambda" {
  name        = "shl_alerts_to_lambda"
  enabled     = true
  sql         = "SELECT *, topic(2) AS device FROM 'shl/+/alerts'"
  sql_version = "2016-03-23"

  lambda {
    function_arn = aws_lambda_function.alert.arn
  }
}

resource "aws_lambda_permission" "allow_iot" {
  statement_id  = "AllowIoTInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.alert.function_name
  principal     = "iot.amazonaws.com"
  source_arn    = aws_iot_topic_rule.alerts_to_lambda.arn
}
