terraform {
  required_version = ">= 1.6"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.5"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.4"
    }
  }

  backend "s3" {
    # Configure via -backend-config flags or a .tfbackend file:
    #   bucket  = "your-terraform-state-bucket"
    #   key     = "ethereum-node/terraform.tfstate"
    #   region  = "us-east-1"
    #   encrypt = true
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = "ethereum-node"
      ManagedBy   = "terraform"
      Environment = var.environment
    }
  }
}
