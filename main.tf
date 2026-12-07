# Smart Home Listener — Phase 0
# S3 bucket (audio clips) -> triggers Lambda -> logs the upload to CloudWatch

terraform {
  required_version = ">= 1.5"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0"
    }
    archive = {
      source = "hashicorp/archive"
    }
    random = {
      source = "hashicorp/random"
    }
  }
}

provider "aws" {
  region = "us-east-1"

  default_tags {
    tags = {
      Project = "smart-home-listener"
      Phase   = "0"
    }
  }
}

locals {
  function_name = "shl-phase0-logger"
}

# --- S3 bucket for clips -----------------------------------------------------

# Bucket names are global, so add a random suffix
resource "random_id" "suffix" {
  byte_length = 4
}

resource "aws_s3_bucket" "clips" {
  bucket        = "shl-clips-${random_id.suffix.hex}"
  force_destroy = true # lets `terraform destroy` delete it even with files inside
}

resource "aws_s3_bucket_public_access_block" "clips" {
  bucket                  = aws_s3_bucket.clips.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# --- IAM role for the Lambda -------------------------------------------------

data "aws_iam_policy_document" "lambda_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "lambda" {
  name               = "${local.function_name}-role"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

# Only permission it needs: write logs to CloudWatch
resource "aws_iam_role_policy_attachment" "lambda_logs" {
  role       = aws_iam_role.lambda.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

# --- Lambda function ---------------------------------------------------------

data "archive_file" "lambda" {
  type        = "zip"
  source_file = "${path.module}/lambda/handler.py"
  output_path = "${path.module}/build/handler.zip"
}

resource "aws_cloudwatch_log_group" "lambda" {
  name              = "/aws/lambda/${local.function_name}"
  retention_in_days = 7 # keeps costs at zero
}

resource "aws_lambda_function" "logger" {
  function_name    = local.function_name
  role             = aws_iam_role.lambda.arn
  runtime          = "python3.12"
  handler          = "handler.lambda_handler"
  filename         = data.archive_file.lambda.output_path
  source_code_hash = data.archive_file.lambda.output_base64sha256
  timeout          = 10

  depends_on = [aws_cloudwatch_log_group.lambda]
}

# --- Wire S3 -> Lambda -------------------------------------------------------

# Allow S3 to invoke the function
resource "aws_lambda_permission" "allow_s3" {
  statement_id  = "AllowS3Invoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.logger.function_name
  principal     = "s3.amazonaws.com"
  source_arn    = aws_s3_bucket.clips.arn
}

# Fire the Lambda on every new object
resource "aws_s3_bucket_notification" "clips" {
  bucket = aws_s3_bucket.clips.id

  lambda_function {
    lambda_function_arn = aws_lambda_function.logger.arn
    events              = ["s3:ObjectCreated:*"]
  }

  depends_on = [aws_lambda_permission.allow_s3]
}

# --- Outputs -----------------------------------------------------------------

output "bucket_name" {
  value = aws_s3_bucket.clips.bucket
}

output "function_name" {
  value = aws_lambda_function.logger.function_name
}
