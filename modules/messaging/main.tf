variable "project_name"       { type = string }
variable "environment"        { type = string }
variable "region"             { type = string }
variable "kms_key_arn"        { type = string }
variable "lambda_role_arn"    { type = string }
variable "log_retention_days" { type = number }

locals {
  name_prefix = "${var.project_name}-${var.environment}-${var.region}"
}

# Dead letter queue — captures failed document processing messages
resource "aws_sqs_queue" "dlq" {
  name                      = "${local.name_prefix}-doc-processing-dlq"
  kms_master_key_id         = var.kms_key_arn
  message_retention_seconds = 1209600 # 14 days

  tags = { Name = "${local.name_prefix}-dlq" }
}

# Main processing queue
resource "aws_sqs_queue" "document_processing" {
  name                       = "${local.name_prefix}-doc-processing"
  kms_master_key_id          = var.kms_key_arn
  visibility_timeout_seconds = 300
  message_retention_seconds  = 86400 # 1 day

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.dlq.arn
    maxReceiveCount     = 3
  })

  tags = { Name = "${local.name_prefix}-doc-processing" }
}

# CloudWatch alarm for DLQ depth
resource "aws_cloudwatch_metric_alarm" "dlq_depth" {
  alarm_name          = "${local.name_prefix}-dlq-depth"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "ApproximateNumberOfMessagesVisible"
  namespace           = "AWS/SQS"
  period              = 300
  statistic           = "Sum"
  threshold           = 0
  alarm_description   = "Messages in DLQ — document processing failures require investigation"

  dimensions = { QueueName = aws_sqs_queue.dlq.name }

  tags = { Name = "${local.name_prefix}-dlq-alarm" }
}

# Lambda for async document processing
resource "aws_cloudwatch_log_group" "lambda" {
  name              = "/aws/lambda/${local.name_prefix}-doc-processor"
  retention_in_days = var.log_retention_days
}

resource "aws_lambda_function" "document_processor" {
  function_name = "${local.name_prefix}-doc-processor"
  role          = var.lambda_role_arn
  handler       = "index.handler"
  runtime       = "nodejs20.x"
  timeout       = 300
  memory_size   = 512

  # Placeholder — replace with actual deployment package
  filename         = data.archive_file.lambda_placeholder.output_path
  source_code_hash = data.archive_file.lambda_placeholder.output_base64sha256

  kms_key_arn = var.kms_key_arn

  environment {
    variables = {
      REGION      = var.region
      ENVIRONMENT = var.environment
    }
  }

  dead_letter_config {
    target_arn = aws_sqs_queue.dlq.arn
  }

  depends_on = [aws_cloudwatch_log_group.lambda]

  tags = { Name = "${local.name_prefix}-doc-processor" }
}

# SQS trigger for Lambda
resource "aws_lambda_event_source_mapping" "sqs_trigger" {
  event_source_arn = aws_sqs_queue.document_processing.arn
  function_name    = aws_lambda_function.document_processor.arn
  batch_size       = 10
  enabled          = true
}

# Placeholder zip for Lambda bootstrap
data "archive_file" "lambda_placeholder" {
  type        = "zip"
  output_path = "/tmp/lambda_placeholder.zip"

  source {
    content  = "exports.handler = async (event) => { console.log(JSON.stringify(event)); };"
    filename = "index.js"
  }
}

output "sqs_queue_url"  { value = aws_sqs_queue.document_processing.url }
output "sqs_queue_arn"  { value = aws_sqs_queue.document_processing.arn }
output "dlq_arn"        { value = aws_sqs_queue.dlq.arn }
output "lambda_arn"     { value = aws_lambda_function.document_processor.arn }
