# -----------------------------------------------------------------------------
# S3 -> Snowflake loading (internal stage)
#
# Snowflake does not read the raw bucket directly: that needs an IAM role it
# can assume, and we cannot create IAM roles in this AWS account. Instead the
# Python ingestion job, which already has S3 access, downloads the Parquet
# files from the raw bucket, uploads them to this internal stage with PUT and
# loads them into RAW with COPY INTO. No AWS credentials are stored in Snowflake.
# -----------------------------------------------------------------------------

resource "snowflake_file_format_parquet" "raw" {
  database         = snowflake_database.cdebite.name
  schema           = snowflake_schema.raw.name
  name             = "PARQUET_FORMAT"
  comment          = "Parquet format for files loaded into RAW"
  use_logical_type = "true"
}

resource "snowflake_stage_internal" "raw" {
  database = snowflake_database.cdebite.name
  schema   = snowflake_schema.raw.name
  name     = "RAW_STAGE"
  comment  = "Internal stage the ingestion job PUTs Parquet files from S3 into"

  file_format {
    format_name = snowflake_file_format_parquet.raw.fully_qualified_name
  }
}

# --- Ingestion role may upload to the stage and use the format for COPY INTO -

# Internal stages take READ (LIST, GET, COPY INTO) and WRITE (PUT, REMOVE)
resource "snowflake_grant_privileges_to_account_role" "ingestion_stage_access" {
  account_role_name = snowflake_account_role.cdebite_ingestion.name
  privileges        = ["READ", "WRITE"]

  on_schema_object {
    object_type = "STAGE"
    object_name = snowflake_stage_internal.raw.fully_qualified_name
  }
}

resource "snowflake_grant_privileges_to_account_role" "ingestion_file_format_usage" {
  account_role_name = snowflake_account_role.cdebite_ingestion.name
  privileges        = ["USAGE"]

  on_schema_object {
    object_type = "FILE FORMAT"
    object_name = snowflake_file_format_parquet.raw.fully_qualified_name
  }
}
