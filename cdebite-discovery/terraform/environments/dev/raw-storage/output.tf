
output "raw_bucket_name" {
  description = "CDEBite raw-data S3 bucket"
  value       = aws_s3_bucket.raw.id
}

output "raw_bucket_arn" {
  description = "ARN of the raw-data bucket"
  value       = aws_s3_bucket.raw.arn
}
