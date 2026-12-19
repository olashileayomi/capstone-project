
terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }

    snowflake = {
      source  = "snowflakedb/snowflake"
      version = "~> 2.25"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

provider "snowflake" {
  organization_name = "EIURJTF"
  account_name      = "MP05231"
  user              = "OLASHILEAYOMI23@GMAIL.COM"
  role              = "ACCOUNTADMIN"
  authenticator     = "SNOWFLAKE_JWT"

  private_key = ephemeral.aws_ssm_parameter.snowflake_private_key.value

  private_key_passphrase = ephemeral.aws_ssm_parameter.snowflake_private_key_passphrase.value

  experimental_features_enabled = ["WRITE_ONLY_ATTRIBUTES"]

  # snowflake_table is still a preview resource in provider 2.25 (raw_tables.tf)
  preview_features_enabled = ["snowflake_table_resource"]
}
