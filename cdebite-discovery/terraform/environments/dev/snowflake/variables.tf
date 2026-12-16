variable "aws_region" {
  description = "AWS region containing CDEBite SSM parameters"
  type        = string
  default     = "eu-central-1"
}

#variable "snowflake_private_key_passphrase" {
#description = "Passphrase for the Snowflake administrator private key"
#type        = string
#sensitive   = true
#}