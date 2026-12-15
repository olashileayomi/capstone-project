
terraform {
  required_version = ">= 1.11.0"

  #backend "s3" {
  #bucket       = "cdebite-tfstate-aa3e39f0-eu-central-1"
  #key          = "dev/raw-storage/terraform.tfstate"
  #region       = "eu-central-1"
  #encrypt      = true
  #use_lockfile = true
  #}

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = "CDEBite"
      Environment = "dev"
      ManagedBy   = "Terraform"
      DataLayer   = "raw"
    }
  }
}

resource "aws_s3_bucket" "raw" {
  bucket        = "cdebite-raw-ha244341-eu-central-1"
  force_destroy = false
}

resource "aws_s3_bucket_versioning" "raw" {
  bucket = aws_s3_bucket.raw.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "raw" {
  bucket = aws_s3_bucket.raw.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "raw" {
  bucket = aws_s3_bucket.raw.id

  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "raw" {
  bucket = aws_s3_bucket.raw.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}
