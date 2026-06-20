variable "environment" {
  description = "Deployment environment (dev, staging, prod)"
  type        = string
  default     = "prod"

  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "Environment must be dev, staging, or prod."
  }
}

variable "project_name" {
  description = "Project name used for resource naming"
  type        = string
  default     = "fintech-docs"
}

# Networking
variable "eu_west_1_vpc_cidr" {
  description = "VPC CIDR for eu-west-1 (Ireland)"
  type        = string
  default     = "10.0.0.0/16"
}

variable "eu_central_1_vpc_cidr" {
  description = "VPC CIDR for eu-central-1 (Frankfurt)"
  type        = string
  default     = "10.1.0.0/16"
}

variable "us_east_1_vpc_cidr" {
  description = "VPC CIDR for us-east-1"
  type        = string
  default     = "10.2.0.0/16"
}

# Compute
variable "ecs_task_cpu" {
  description = "ECS task CPU units (1024 = 1 vCPU)"
  type        = number
  default     = 512
}

variable "ecs_task_memory" {
  description = "ECS task memory in MB"
  type        = number
  default     = 1024
}

variable "ecs_desired_count" {
  description = "Desired number of ECS tasks"
  type        = number
  default     = 2
}

# Database
variable "aurora_instance_class" {
  description = "Aurora instance class"
  type        = string
  default     = "db.t4g.medium"
}

variable "aurora_database_name" {
  description = "Aurora database name"
  type        = string
  default     = "fintech_docs"
}

# Retention
variable "s3_document_retention_days" {
  description = "Number of days before documents are archived to Glacier"
  type        = number
  default     = 365
}

variable "log_retention_days" {
  description = "CloudWatch log retention in days"
  type        = number
  default     = 90
}

# Domain
variable "domain_name" {
  description = "Root domain name for the platform"
  type        = string
  default     = "example.com"
}
