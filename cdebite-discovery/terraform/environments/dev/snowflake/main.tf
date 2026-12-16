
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

  default_role = snowflake_account_role.cdebite_ingestion.name

  default_secondary_roles_option = "NONE"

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

# Read access to STAGING
resource "snowflake_grant_privileges_to_account_role" "transform_staging_usage" {
  account_role_name = snowflake_account_role.cdebite_transform.name
  privileges        = ["USAGE"]

  on_schema {
    schema_name = snowflake_schema.staging.fully_qualified_name
  }
}

# Read existing staging tables
resource "snowflake_grant_privileges_to_account_role" "transform_staging_tables" {
  account_role_name = snowflake_account_role.cdebite_transform.name
  privileges        = ["SELECT"]

  on_schema_object {
    all {
      object_type_plural = "TABLES"
      in_schema          = snowflake_schema.staging.fully_qualified_name
    }
  }
}

# Read future staging tables
resource "snowflake_grant_privileges_to_account_role" "transform_future_staging_tables" {
  account_role_name = snowflake_account_role.cdebite_transform.name
  privileges        = ["SELECT"]

  on_schema_object {
    future {
      object_type_plural = "TABLES"
      in_schema          = snowflake_schema.staging.fully_qualified_name
    }
  }
}

# Build models in INTERMEDIATE
resource "snowflake_grant_privileges_to_account_role" "transform_intermediate_access" {
  account_role_name = snowflake_account_role.cdebite_transform.name
  privileges        = ["USAGE", "CREATE TABLE", "CREATE VIEW"]

  on_schema {
    schema_name = snowflake_schema.intermediate.fully_qualified_name
  }
}

# Build models in MARTS
resource "snowflake_grant_privileges_to_account_role" "transform_marts_access" {
  account_role_name = snowflake_account_role.cdebite_transform.name
  privileges        = ["USAGE", "CREATE TABLE", "CREATE VIEW"]

  on_schema {
    schema_name = snowflake_schema.marts.fully_qualified_name
  }
}

resource "snowflake_grant_privileges_to_account_role" "transform_intermediate_objects" {
  account_role_name = snowflake_account_role.cdebite_transform.name
  privileges        = ["SELECT"]

  on_schema_object {
    all {
      object_type_plural = "TABLES"
      in_schema          = snowflake_schema.intermediate.fully_qualified_name
    }
  }
}

resource "snowflake_grant_privileges_to_account_role" "transform_marts_objects" {
  account_role_name = snowflake_account_role.cdebite_transform.name
  privileges        = ["SELECT"]

  on_schema_object {
    all {
      object_type_plural = "TABLES"
      in_schema          = snowflake_schema.marts.fully_qualified_name
    }
  }
}