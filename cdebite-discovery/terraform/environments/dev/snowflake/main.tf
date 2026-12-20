
resource "snowflake_account_role" "cdebite_ingestion" {
  name    = "CDEBITE_INGESTION_ROLE"
  comment = "Dedicated role for CDEBite data ingestion workloads"
}

resource "snowflake_service_user" "cdebite_ingestion" {
  name         = "CDEBITE_INGESTION_SVC"
  login_name   = "CDEBITE_INGESTION_SVC"
  display_name = "CDEBite Ingestion Service"
  comment      = "Service user for CDEBite Python data ingestion"

  disabled = "false"

  default_role      = snowflake_account_role.cdebite_ingestion.name
  default_warehouse = snowflake_warehouse.cdebite_ingestion.name
  default_namespace = "${snowflake_database.cdebite.name}.${snowflake_schema.raw.name}"

  default_secondary_roles_option = "NONE"

  # Sessions (ingestion and dbt) run in UTC instead of the account default
  # (America/Los_Angeles), so loaded and derived timestamps are in UTC.
  timezone = "UTC"

  rsa_public_key_wo = ephemeral.aws_ssm_parameter.snowflake_public_key.value

  rsa_public_key_wo_version = 1
}

resource "snowflake_grant_account_role" "cdebite_ingestion" {
  role_name = snowflake_account_role.cdebite_ingestion.name
  user_name = snowflake_service_user.cdebite_ingestion.name
}


resource "snowflake_account_role" "cdebite_transform" {
  name    = "CDEBITE_TRANSFORM_ROLE"
  comment = "Dedicated role for dbt transformation workloads"
}

# Assign the transformation role to the existing service user
resource "snowflake_grant_account_role" "cdebite_transform" {
  role_name = snowflake_account_role.cdebite_transform.name
  user_name = snowflake_service_user.cdebite_ingestion.name
}

# Allow transformation role to use the existing warehouse
resource "snowflake_grant_privileges_to_account_role" "transform_warehouse_usage" {
  account_role_name = snowflake_account_role.cdebite_transform.name
  privileges        = ["USAGE"]

  on_account_object {
    object_type = "WAREHOUSE"
    object_name = snowflake_warehouse.cdebite_ingestion.name
  }
}

# Database access
resource "snowflake_grant_privileges_to_account_role" "transform_database_usage" {
  account_role_name = snowflake_account_role.cdebite_transform.name
  privileges        = ["USAGE"]

  on_account_object {
    object_type = "DATABASE"
    object_name = snowflake_database.cdebite.name
  }
}

# ---------------------------------------------------------------------------
# RAW: read-only for dbt (data is written by the ingestion role)
# ---------------------------------------------------------------------------
resource "snowflake_grant_privileges_to_account_role" "transform_raw_usage" {
  account_role_name = snowflake_account_role.cdebite_transform.name
  privileges        = ["USAGE"]

  on_schema {
    schema_name = snowflake_schema.raw.fully_qualified_name
  }
}

resource "snowflake_grant_privileges_to_account_role" "transform_raw_tables" {
  account_role_name = snowflake_account_role.cdebite_transform.name
  privileges        = ["SELECT"]

  on_schema_object {
    all {
      object_type_plural = "TABLES"
      in_schema          = snowflake_schema.raw.fully_qualified_name
    }
  }
}

resource "snowflake_grant_privileges_to_account_role" "transform_future_raw_tables" {
  account_role_name = snowflake_account_role.cdebite_transform.name
  privileges        = ["SELECT"]

  on_schema_object {
    future {
      object_type_plural = "TABLES"
      in_schema          = snowflake_schema.raw.fully_qualified_name
    }
  }
}

# ---------------------------------------------------------------------------
# STAGING / INTERMEDIATE / MARTS: dbt builds (and therefore owns) these objects
# ---------------------------------------------------------------------------
resource "snowflake_grant_privileges_to_account_role" "transform_staging_access" {
  account_role_name = snowflake_account_role.cdebite_transform.name
  privileges        = ["USAGE", "CREATE TABLE", "CREATE VIEW"]

  on_schema {
    schema_name = snowflake_schema.staging.fully_qualified_name
  }
}

resource "snowflake_grant_privileges_to_account_role" "transform_intermediate_access" {
  account_role_name = snowflake_account_role.cdebite_transform.name
  privileges        = ["USAGE", "CREATE TABLE", "CREATE VIEW"]

  on_schema {
    schema_name = snowflake_schema.intermediate.fully_qualified_name
  }
}

resource "snowflake_grant_privileges_to_account_role" "transform_marts_access" {
  account_role_name = snowflake_account_role.cdebite_transform.name
  privileges        = ["USAGE", "CREATE TABLE", "CREATE VIEW"]

  on_schema {
    schema_name = snowflake_schema.marts.fully_qualified_name
  }
}

# ---------------------------------------------------------------------------
# Role hierarchy: custom roles roll up to SYSADMIN (Snowflake best practice),
# so SYSADMIN can manage the objects they own and they appear in the
# Snowsight role graph.
# ---------------------------------------------------------------------------
resource "snowflake_grant_account_role" "ingestion_to_sysadmin" {
  role_name        = snowflake_account_role.cdebite_ingestion.name
  parent_role_name = "SYSADMIN"
}

resource "snowflake_grant_account_role" "transform_to_sysadmin" {
  role_name        = snowflake_account_role.cdebite_transform.name
  parent_role_name = "SYSADMIN"
}
