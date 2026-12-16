resource "snowflake_database" "cdebite" {
  name    = "CDEBITE_DB"
  comment = "Main database for the CDEBite data platform"
}

resource "snowflake_schema" "staging" {
  database = snowflake_database.cdebite.name
  name     = "STAGING"
  comment  = "Source data loaded from the S3 raw layer with light transformations"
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

resource "snowflake_grant_privileges_to_account_role" "ingestion_staging_access" {
  account_role_name = snowflake_account_role.cdebite_ingestion.name
  privileges        = ["USAGE", "CREATE TABLE"]

  on_schema {
    schema_name = snowflake_schema.staging.fully_qualified_name
  }
}