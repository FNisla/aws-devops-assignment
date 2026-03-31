terraform {
  required_version = ">= 1.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.0"
    }
  }
}

provider "aws" {
  region  = var.region
  profile = "aws-assignment"

  # Default tags applied to every resource created by this provider
  # Assignment requirement: all resources MUST carry these tags
  default_tags {
    tags = {
      SBU         = "HMS"
      Environment = var.environment
      Project     = "AWS-Assignment"
      Owner       = var.owner
      ManagedBy   = "terraform"
    }
  }
}
