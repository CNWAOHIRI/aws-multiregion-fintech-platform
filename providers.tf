terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  # Remote state — use S3 backend in production
  # backend "s3" {
  #   bucket         = "your-terraform-state-bucket"
  #   key            = "fintech-docs/terraform.tfstate"
  #   region         = "eu-west-1"
  #   encrypt        = true
  #   dynamodb_table = "terraform-state-lock"
  # }
}

# Primary region — Ireland
provider "aws" {
  alias  = "eu_west_1"
  region = "eu-west-1"

  default_tags {
    tags = {
      Project     = "fintech-document-platform"
      Environment = var.environment
      ManagedBy   = "terraform"
      GDPRZone    = "eu"
    }
  }
}

# Passive failover — Frankfurt (GDPR compliant)
provider "aws" {
  alias  = "eu_central_1"
  region = "eu-central-1"

  default_tags {
    tags = {
      Project     = "fintech-document-platform"
      Environment = var.environment
      ManagedBy   = "terraform"
      GDPRZone    = "eu"
    }
  }
}

# US region — separate data boundary
provider "aws" {
  alias  = "us_east_1"
  region = "us-east-1"

  default_tags {
    tags = {
      Project     = "fintech-document-platform"
      Environment = var.environment
      ManagedBy   = "terraform"
      GDPRZone    = "us"
    }
  }
}

# CloudFront requires us-east-1 for ACM certificates
provider "aws" {
  alias  = "us_east_1_acm"
  region = "us-east-1"
}
