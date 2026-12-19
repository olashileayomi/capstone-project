
output "ingestion_warehouse_name" {
  description = "CDEBite ingestion compute warehouse"
  value       = snowflake_warehouse.cdebite_ingestion.name
}

output "cdebite_database_name" {
  description = "CDEBite Snowflake database"
  value       = snowflake_database.cdebite.name
}

output "cdebite_schemas" {
  description = "Schemas created in the CDEBite database"
  value = [
    snowflake_schema.raw.name,
    snowflake_schema.staging.name,
    snowflake_schema.intermediate.name,
    snowflake_schema.marts.name
  ]
}

output "raw_stage_name" {
  description = "Internal stage the ingestion job PUTs files into before COPY INTO"
  value       = snowflake_stage_internal.raw.fully_qualified_name
}
