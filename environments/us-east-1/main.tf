terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = "us-east-1"

  default_tags {
    tags = {
      Project     = "fintech-document-platform"
      Environment = var.environment
      Region      = "us-east-1"
      ManagedBy   = "terraform"
      GDPRZone    = "us"
      DataBoundary = "us-only"
    }
  }
}

variable "environment"          { type = string  default = "prod" }
variable "aurora_instance_class" { type = string  default = "db.t4g.medium" }
variable "ecs_desired_count"    { type = number  default = 2 }
variable "container_image"      { type = string  default = "nginx:latest" }

# US region is fully independent — no data shared with EU
# This enforces the GDPR data boundary

module "networking" {
  source       = "../../modules/networking"
  project_name = "fintech-docs"
  environment  = var.environment
  region       = "us-east-1"
  vpc_cidr     = "10.2.0.0/16"
}

module "security" {
  source       = "../../modules/security"
  project_name = "fintech-docs"
  environment  = var.environment
  region       = "us-east-1"
}

module "storage" {
  source                  = "../../modules/storage"
  project_name            = "fintech-docs"
  environment             = var.environment
  region                  = "us-east-1"
  kms_key_arn             = module.security.kms_key_arn
  private_subnet_ids      = module.networking.private_subnet_ids
  aurora_sg_id            = module.networking.aurora_sg_id
  aurora_instance_class   = var.aurora_instance_class
  aurora_database_name    = "fintech_docs"
  document_retention_days = 365
  is_primary_region       = true  # US has its own independent primary
}

module "messaging" {
  source             = "../../modules/messaging"
  project_name       = "fintech-docs"
  environment        = var.environment
  region             = "us-east-1"
  kms_key_arn        = module.security.kms_key_arn
  lambda_role_arn    = module.security.lambda_role_arn
  log_retention_days = 90
}

module "compute" {
  source               = "../../modules/compute"
  project_name         = "fintech-docs"
  environment          = var.environment
  region               = "us-east-1"
  vpc_id               = module.networking.vpc_id
  public_subnet_ids    = module.networking.public_subnet_ids
  private_subnet_ids   = module.networking.private_subnet_ids
  alb_sg_id            = module.networking.alb_sg_id
  ecs_sg_id            = module.networking.ecs_sg_id
  ecs_execution_role_arn = module.security.ecs_execution_role_arn
  ecs_task_role_arn    = module.security.ecs_task_role_arn
  task_cpu             = 512
  task_memory          = 1024
  desired_count        = var.ecs_desired_count
  log_retention_days   = 90
  aurora_endpoint      = module.storage.aurora_cluster_endpoint
  s3_bucket_name       = module.storage.s3_bucket_name
  sqs_queue_url        = module.messaging.sqs_queue_url
  container_image      = var.container_image
}

output "alb_dns_name"    { value = module.compute.alb_dns_name }
output "aurora_endpoint" { value = module.storage.aurora_cluster_endpoint }
output "s3_bucket_name"  { value = module.storage.s3_bucket_name }
