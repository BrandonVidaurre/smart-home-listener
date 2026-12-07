# Smart Home Listener — Phase 0

Edge-to-cloud ML pipeline, built with Terraform on AWS.

An ESP32-S3 with a microphone will detect sounds like a smoke alarm or a dog barking and send clips to AWS. AWS stores the clips, retrains the model and pushes updates back to the device.

**Phase 0 (this repo):** the cloud landing zone. An S3 upload triggers a Lambda that logs the event to CloudWatch.

## Architecture

```
S3 bucket (clips) → S3 event notification → Lambda (Python 3.12) → CloudWatch Logs
```

## What Terraform builds (9 resources)

- S3 bucket with a random suffix and all public access blocked
- IAM role for the Lambda, with logging permissions only (least privilege)
- Lambda function, zipped from `lambda/handler.py`
- CloudWatch log group with 7-day retention
- Lambda permission and S3 notification that fire on every new object

Everything deploys to `us-east-1` and is tagged `Project = smart-home-listener`, `Phase = 0`.

## Repo layout

```
.
├── main.tf              # all infrastructure
├── lambda/handler.py    # Lambda that logs each upload
└── .terraform.lock.hcl  # pinned provider versions
```

## Prerequisites

- Terraform 1.5 or newer
- AWS credentials configured locally (for example with `aws configure`)

## Deploy

```sh
terraform init
terraform plan
terraform apply
```

When it finishes, Terraform prints two outputs: `bucket_name` and `function_name`.

## Test

1. Upload any file to the `shl-clips-*` bucket (the `bucket_name` output).
2. Open CloudWatch log group `/aws/lambda/shl-phase0-logger`.
3. The newest stream shows a line like:

   ```json
   {"msg": "new clip", "bucket": "shl-clips-1a2b3c4d", "key": "test.wav", "bytes": 1234}
   ```

## Cost

Stays in the AWS free tier. Tear it all down with `terraform destroy`. The bucket is set to `force_destroy`, so it is deleted even if clips are still inside.

## Roadmap

- **Phase 1:** ESP32-S3 sends clips securely through AWS IoT Core
- **Phase 2:** Retraining pipeline on collected clips
- **Phase 3:** Over-the-air model updates back to the device
