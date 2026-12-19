# -----------------------------------------------------------------------------
# RAW landing tables
#
# Every source entity lands in its own table with the same shape: the whole
# source row as one VARIANT, plus load metadata. Loads never fail on messy or
# drifting source data; dbt staging extracts, casts and cleans each field.
#
# Loaded by the ingestion job with:
#   COPY INTO RAW.<table> (record, _source_file, _file_row_number, _loaded_at, _batch_id)
#   FROM (SELECT $1, METADATA$FILENAME, METADATA$FILE_ROW_NUMBER,
#                CURRENT_TIMESTAMP(), '<airflow run id>'
#         FROM @RAW.RAW_STAGE/<source>/<entity>/)
#   FILE_FORMAT = (FORMAT_NAME = 'RAW.PARQUET_FORMAT')
# -----------------------------------------------------------------------------

locals {
  # table name => description; names are <SOURCE>__<ENTITY>
  raw_tables = {
    SUPABASE__USERS                          = "Supabase users"
    SUPABASE__RESTAURANTS                    = "Supabase restaurants"
    SUPABASE__ORDERS                         = "Supabase orders"
    SUPABASE__ORDER_ITEMS                    = "Supabase order line items"
    SUPABASE__PAYMENTS                       = "Supabase payment attempts"
    SUPABASE__COURIERS                       = "Supabase couriers"
    S3__APP_EVENTS                           = "App clickstream events from the S3 event lake"
    S3__DRIVER_GPS_PINGS                     = "Courier GPS telemetry from the S3 event lake"
    GSHEETS__COURIER_SHIFTS_INCENTIVES       = "Google Sheet: courier shifts and incentive rates"
    GSHEETS__MARKETING_CAMPAIGNS_PROMOS      = "Google Sheet: marketing campaigns and promo codes"
    GSHEETS__RESTAURANT_COMMISSION_CONTRACTS = "Google Sheet: restaurant commission contracts"
    GSHEETS__SUPPORT_REFUNDS_DISPUTES        = "Google Sheet: support refunds and disputes"
  }
}

resource "snowflake_table" "raw" {
  for_each = local.raw_tables

  database = snowflake_database.cdebite.name
  schema   = snowflake_schema.raw.name
  name     = each.key
  comment  = "${each.value}. One VARIANT row per source record; cleaned in dbt staging."

  column {
    name    = "RECORD"
    type    = "VARIANT"
    comment = "The full source row as loaded from Parquet"
  }

  column {
    name    = "_SOURCE_FILE"
    type    = "VARCHAR"
    comment = "Staged file the row was loaded from (METADATA$FILENAME)"
  }

  column {
    name    = "_FILE_ROW_NUMBER"
    type    = "NUMBER(38,0)"
    comment = "Row number within the source file (METADATA$FILE_ROW_NUMBER)"
  }

  column {
    name    = "_LOADED_AT"
    type    = "TIMESTAMP_TZ(9)"
    comment = "When the row was loaded into Snowflake"
  }

  column {
    name    = "_BATCH_ID"
    type    = "VARCHAR"
    comment = "Orchestrator run that loaded the row"
  }
}

# Ingestion appends to the RAW tables and reads them (e.g. for row counts and
# watermarks). Terraform owns the tables, so ingestion needs no CREATE TABLE.
resource "snowflake_grant_privileges_to_account_role" "ingestion_raw_tables" {
  for_each = snowflake_table.raw

  account_role_name = snowflake_account_role.cdebite_ingestion.name
  privileges        = ["INSERT", "SELECT"]

  on_schema_object {
    object_type = "TABLE"
    object_name = each.value.fully_qualified_name
  }
}
