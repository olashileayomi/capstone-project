
output "terraform_state_bucket_name" {
  description = "S3 bucket storing Terraform state"
  value       = aws_s3_bucket.terraform_state.id
}

output "terraform_state_bucket_arn" {
  description = "ARN of the Terraform state bucket"
  value       = aws_s3_bucket.terraform_state.arn
}

output "aws_region" {
  value = var.aws_region
}
