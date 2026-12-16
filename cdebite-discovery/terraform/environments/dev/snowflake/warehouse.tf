
resource "snowflake_warehouse" "cdebite_ingestion" {
  name           = "CDEBITE_INGESTION_WH"
  warehouse_type = "STANDARD"
  warehouse_size = "XSMALL"

  auto_suspend        = 60
  auto_resume         = "true"
  initially_suspended = true

  max_cluster_count = 1
  min_cluster_count = 1

  comment = "Dedicated compute warehouse for CDEBite ingestion workloads"
}

resource "snowflake_grant_privileges_to_account_role" "ingestion_warehouse_usage" {
  account_role_name = snowflake_account_role.cdebite_ingestion.name

  privileges = ["USAGE"]

  on_account_object {
    object_type = "WAREHOUSE"
    object_name = snowflake_warehouse.cdebite_ingestion.name
  }
}
