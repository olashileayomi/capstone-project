resource "snowflake_database" "cdebite" {
  name    = "CDEBITE_DB"
  comment = "Main database for the CDEBite data platform"
}

resource "snowflake_schema" "raw" {
  database = snowflake_database.cdebite.name
  name     = "RAW"
  comment  = "Untransformed data loaded from the S3 raw layer by the ingestion role"
}

resource "snowflake_schema" "staging" {
  database = snowflake_database.cdebite.name
  name     = "STAGING"
  comment  = "dbt staging models: renamed, typed and lightly cleaned views over RAW"
}

resource "snowflake_schema" "intermediate" {
  database = snowflake_database.cdebite.name
  name     = "INTERMEDIATE"
  comment  = "Cleaned, standardized and integrated data models"
}

resource "snowflake_schema" "marts" {
  database = snowflake_database.cdebite.name
  name     = "MARTS"
  comment  = "Dimensional models and analytics-ready data"
}

resource "snowflake_grant_privileges_to_account_role" "ingestion_database_usage" {
  account_role_name = snowflake_account_role.cdebite_ingestion.name
  privileges        = ["USAGE"]

  on_account_object {
    object_type = "DATABASE"
    object_name = snowflake_database.cdebite.name
  }
}

# Ingestion lands data in RAW only. The RAW tables are created by Terraform
# (raw_tables.tf), so ingestion needs only USAGE here plus per-table grants.
resource "snowflake_grant_privileges_to_account_role" "ingestion_raw_access" {
  account_role_name = snowflake_account_role.cdebite_ingestion.name
  privileges        = ["USAGE"]

  on_schema {
    schema_name = snowflake_schema.raw.fully_qualified_name
  }
}
