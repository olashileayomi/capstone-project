
data "aws_caller_identity" "current" {}

ephemeral "aws_ssm_parameter" "snowflake_private_key" {
  arn = "arn:aws:ssm:${var.aws_region}:${data.aws_caller_identity.current.account_id}:parameter/production/cdebite/ha-snowflake/private-key"

  with_decryption = true
}

ephemeral "aws_ssm_parameter" "snowflake_private_key_passphrase" {
  arn = "arn:aws:ssm:${var.aws_region}:${data.aws_caller_identity.current.account_id}:parameter/production/cdebite/ha-snowflake/private-key-passphrase"

  with_decryption = true
}


ephemeral "aws_ssm_parameter" "snowflake_public_key" {
  arn = "arn:aws:ssm:${var.aws_region}:${data.aws_caller_identity.current.account_id}:parameter/production/cdebite/ha-snowflake/public-key"

  with_decryption = false
}
