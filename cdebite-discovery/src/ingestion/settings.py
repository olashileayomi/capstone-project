"""Configuration for the CDEBite ingestion pipelines.

Everything that differs between environments can be overridden with an
environment variable; the defaults are the dev values. No secrets live here:
credentials are read from AWS SSM Parameter Store at run time.
"""

import os
from dataclasses import dataclass

AWS_REGION = os.getenv("AWS_REGION", "eu-central-1")

# Our raw data lake: every source lands here as Parquet before Snowflake.
RAW_LAKE_BUCKET = os.getenv("RAW_LAKE_BUCKET", "cdebite-raw-ha244341-eu-central-1")

# --- Supabase (PostgreSQL) ---------------------------------------------------

SUPABASE_SCHEMA = os.getenv("SUPABASE_SCHEMA", "cde_capstone_project")

# Rows fetched per round trip and written per Parquet part file.
SUPABASE_BATCH_SIZE = int(os.getenv("SUPABASE_BATCH_SIZE", "50000"))

# table -> column used to pick up new and changed rows. order_items and
# couriers have no updated_at, so only new rows are picked up for them.
SUPABASE_TABLES: dict[str, str] = {
    "users": "updated_at",
    "restaurants": "updated_at",
    "orders": "updated_at",
    "order_items": "created_at",
    "payments": "updated_at",
    "couriers": "created_at",
}

# --- S3 event streams (provided by CDEBite) ----------------------------------

SOURCE_EVENTS_BUCKET = os.getenv("SOURCE_EVENTS_BUCKET", "cde-capstone-project")
SOURCE_EVENTS_PREFIX = os.getenv("SOURCE_EVENTS_PREFIX", "cdebite")
S3_EVENT_ENTITIES = ("app_events", "driver_gps_pings")

# Partitions can arrive late, so each run re-checks this many days back.
# Unchanged partitions are skipped (compared by source ETag).
S3_LOOKBACK_DAYS = int(os.getenv("S3_LOOKBACK_DAYS", "3"))

# --- Google Drive trackers ---------------------------------------------------


@dataclass(frozen=True)
class GoogleSheet:
    entity: str  # name used in the lake and in Snowflake
    file_id: str  # Google Drive file ID


GSHEETS: tuple[GoogleSheet, ...] = (
    GoogleSheet(
        "courier_shifts_incentives",
        os.getenv("GSHEET_COURIER_SHIFTS_ID", "1vMNjNzMD9mYjNp_3T809BuiiXz6xsI60"),
    ),
    GoogleSheet(
        "marketing_campaigns_promos",
        os.getenv("GSHEET_MARKETING_PROMOS_ID", "1L8WU3M174rb0kA3oBgE8V2vbNEuzU-n6"),
    ),
    # Source file is named "restuarant_..."; we use the correct spelling.
    GoogleSheet(
        "restaurant_commission_contracts",
        os.getenv("GSHEET_COMMISSION_CONTRACTS_ID", "1FryF5bGvhE72tGuAJD5USipU3qvHdkhr"),
    ),
    GoogleSheet(
        "support_refunds_disputes",
        os.getenv("GSHEET_SUPPORT_REFUNDS_ID", "1rJ-SOENesn8Sp2-__FQ1CvBklSl4S0TG"),
    ),
)

# --- Snowflake ---------------------------------------------------------------

SNOWFLAKE_ACCOUNT = os.getenv("SNOWFLAKE_ACCOUNT", "EIURJTF-MP05231")
SNOWFLAKE_USER = os.getenv("SNOWFLAKE_INGESTION_USER", "CDEBITE_INGESTION_SVC")
SNOWFLAKE_ROLE = os.getenv("SNOWFLAKE_INGESTION_ROLE", "CDEBITE_INGESTION_ROLE")
SNOWFLAKE_WAREHOUSE = os.getenv("SNOWFLAKE_WAREHOUSE", "CDEBITE_INGESTION_WH")
SNOWFLAKE_DATABASE = os.getenv("SNOWFLAKE_DATABASE", "CDEBITE_DB")
SNOWFLAKE_SCHEMA = "RAW"
SNOWFLAKE_STAGE = "RAW.RAW_STAGE"
SNOWFLAKE_FILE_FORMAT = "RAW.PARQUET_FORMAT"


def raw_table_name(source: str, entity: str) -> str:
    """RAW table for a source entity, e.g. ("supabase", "orders") -> SUPABASE__ORDERS."""
    return f"{source}__{entity}".upper()
