variable "project_name"              { type = string }
variable "environment"               { type = string }
variable "region"                    { type = string }
variable "kms_key_arn"               { type = string }
variable "private_subnet_ids"        { type = list(string) }
variable "aurora_sg_id"              { type = string }
variable "aurora_instance_class"     { type = string }
variable "aurora_database_name"      { type = string }
variable "document_retention_days"   { type = number }
variable "is_primary_region"         { type = bool    default = false }
variable "global_cluster_id"         { type = string  default = "" }

locals {
  name_prefix = "${var.project_name}-${var.environment}-${var.region}"
}

# S3 bucket for document storage
resource "aws_s3_bucket" "documents" {
  bucket = "${local.name_prefix}-documents"

  tags = { Name = "${local.name_prefix}-documents", DataClassification = "confidential" }
}

# Block all public access — documents are private
resource "aws_s3_bucket_public_access_block" "documents" {
  bucket                  = aws_s3_bucket.documents.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Enforce encryption at rest with KMS
resource "aws_s3_bucket_server_side_encryption_configuration" "documents" {
  bucket = aws_s3_bucket.documents.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = var.kms_key_arn
    }
    bucket_key_enabled = true
  }
}

# Versioning — required for GDPR right-to-erasure audit trail
resource "aws_s3_bucket_versioning" "documents" {
  bucket = aws_s3_bucket.documents.id
  versioning_configuration { status = "Enabled" }
}

# Lifecycle — move to Glacier after retention period, delete after 7 years
resource "aws_s3_bucket_lifecycle_configuration" "documents" {
  bucket = aws_s3_bucket.documents.id

  rule {
    id     = "archive-and-expire"
    status = "Enabled"

    transition {
      days          = var.document_retention_days
      storage_class = "GLACIER"
    }

    expiration {
      days = 2555 # 7 years — financial document retention requirement
    }

    noncurrent_version_expiration {
      noncurrent_days = 30
    }
  }
}

# Enforce HTTPS only
resource "aws_s3_bucket_policy" "documents" {
  bucket = aws_s3_bucket.documents.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "DenyNonHTTPS"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = [
          "${aws_s3_bucket.documents.arn}",
          "${aws_s3_bucket.documents.arn}/*"
        ]
        Condition = {
          Bool = { "aws:SecureTransport" = "false" }
        }
      }
    ]
  })
}

# Aurora Global Database — primary region creates it, failover region joins
resource "aws_rds_global_cluster" "main" {
  count                     = var.is_primary_region ? 1 : 0
  global_cluster_identifier = "${var.project_name}-${var.environment}-global"
  engine                    = "aurora-postgresql"
  engine_version            = "15.4"
  database_name             = var.aurora_database_name
  storage_encrypted         = true
}

resource "aws_db_subnet_group" "aurora" {
  name       = "${local.name_prefix}-aurora-subnet-group"
  subnet_ids = var.private_subnet_ids
  tags       = { Name = "${local.name_prefix}-aurora-subnet-group" }
}

resource "aws_rds_cluster" "aurora" {
  cluster_identifier        = "${local.name_prefix}-aurora"
  engine                    = "aurora-postgresql"
  engine_version            = "15.4"
  database_name             = var.is_primary_region ? var.aurora_database_name : null
  master_username           = var.is_primary_region ? "dbadmin" : null
  manage_master_user_password = var.is_primary_region ? true : null

  global_cluster_identifier  = var.is_primary_region ? aws_rds_global_cluster.main[0].id : var.global_cluster_id
  db_subnet_group_name       = aws_db_subnet_group.aurora.name
  vpc_security_group_ids     = [var.aurora_sg_id]
  kms_key_id                 = var.kms_key_arn
  storage_encrypted          = true
  backup_retention_period    = 7
  deletion_protection        = true
  skip_final_snapshot        = false
  final_snapshot_identifier  = "${local.name_prefix}-aurora-final"

  enabled_cloudwatch_logs_exports = ["postgresql"]

  tags = { Name = "${local.name_prefix}-aurora" }
}

resource "aws_rds_cluster_instance" "aurora" {
  count              = 2
  identifier         = "${local.name_prefix}-aurora-${count.index + 1}"
  cluster_identifier = aws_rds_cluster.aurora.id
  instance_class     = var.aurora_instance_class
  engine             = aws_rds_cluster.aurora.engine
  engine_version     = aws_rds_cluster.aurora.engine_version

  performance_insights_enabled = true
  monitoring_interval          = 60

  tags = { Name = "${local.name_prefix}-aurora-instance-${count.index + 1}" }
}

output "s3_bucket_name"          { value = aws_s3_bucket.documents.bucket }
output "s3_bucket_arn"           { value = aws_s3_bucket.documents.arn }
output "aurora_cluster_endpoint" { value = aws_rds_cluster.aurora.endpoint }
output "aurora_reader_endpoint"  { value = aws_rds_cluster.aurora.reader_endpoint }
output "aurora_cluster_id"       { value = aws_rds_cluster.aurora.cluster_identifier }
output "global_cluster_id"       { value = var.is_primary_region ? aws_rds_global_cluster.main[0].id : var.global_cluster_id }
