# cdebite_analytics

dbt project that turns CDEBite's raw data in Snowflake into analytics-ready
models. Runs on the dbt Fusion engine.

## Layers

| Layer | Schema | Built by | Materialization | Purpose |
|---|---|---|---|---|
| Raw | `RAW` | Ingestion (Python, via `PUT` + `COPY INTO`) | tables (Terraform) | Exact copy of each source row as one `RECORD` VARIANT plus `_SOURCE_FILE`, `_FILE_ROW_NUMBER`, `_LOADED_AT`, `_BATCH_ID` |
| Staging | `STAGING` | dbt | views | One model per source table: extract fields from `RECORD`, cast, clean, deduplicate |
| Intermediate | `INTERMEDIATE` | dbt | views | Joins and business logic shared by marts |
| Marts | `MARTS` | dbt | tables | Dimensional models (facts and dimensions) for analytics |

Schemas map 1:1 to the ones Terraform creates (see
`macros/generate_schema_name.sql`); dbt never creates schemas.

## Sources

| Source | RAW tables |
|---|---|
| `supabase` | `SUPABASE__USERS`, `__RESTAURANTS`, `__ORDERS`, `__ORDER_ITEMS`, `__PAYMENTS`, `__COURIERS` |
| `s3` | `S3__APP_EVENTS`, `S3__DRIVER_GPS_PINGS` |
| `gsheets` | `GSHEETS__COURIER_SHIFTS_INCENTIVES`, `__MARKETING_CAMPAIGNS_PROMOS`, `__RESTAURANT_COMMISSION_CONTRACTS`, `__SUPPORT_REFUNDS_DISPUTES` |

## Running locally

Set the connection environment variables (see `profiles.yml`), then from this
folder:

```bash
export SNOWFLAKE_PRIVATE_KEY_PATH=~/.config/cdebite/snowflake/dbt_service_key.p8
export DBT_PRIVATE_KEY_PASSPHRASE=...   # never commit this
dbt deps
dbt debug --profiles-dir .
dbt build --profiles-dir .
dbt source freshness --profiles-dir .
```
