"""Extract Supabase (PostgreSQL) tables to the raw lake.

Incremental: each run extracts the rows whose watermark column (updated_at,
or created_at where there is none) falls in a half-open window
[window_start, window_end). In Airflow that window is the DAG run's data
interval, so reruns and backfills read exactly the same rows.

Full: with no window, the whole table is extracted (first load, or a refresh).

Lake layout:
    supabase/<table>/window=<start>__<end>/part-00000.parquet
    supabase/<table>/full/batch=<batch_id>/part-00000.parquet

Re-running the same window reuses the files already in the lake (unless
force=True), so Snowflake sees identical files and skips them on COPY.
"""

import logging
import uuid
from datetime import datetime

import pyarrow as pa
from psycopg import sql

from src.config.supabase_db_conn import get_connection
from src.ingestion import lake, settings

log = logging.getLogger(__name__)

_TS_FORMAT = "%Y%m%dT%H%M%SZ"


def _to_arrow_value(value):
    """psycopg returns UUID objects; Parquet has no UUID type, so use text."""
    return str(value) if isinstance(value, uuid.UUID) else value


def _window_prefix(table: str, window_start: datetime | None, window_end: datetime | None,
                   batch_id: str) -> str:
    if window_start is None:
        return f"supabase/{table}/full/batch={lake.safe_key_part(batch_id)}/"
    return (
        f"supabase/{table}/window="
        f"{window_start.strftime(_TS_FORMAT)}__{window_end.strftime(_TS_FORMAT)}/"
    )


def _query(table: str, watermark: str, incremental: bool) -> sql.Composed:
    base = sql.SQL("SELECT * FROM {schema}.{table}").format(
        schema=sql.Identifier(settings.SUPABASE_SCHEMA),
        table=sql.Identifier(table),
    )
    if not incremental:
        return base
    return sql.SQL("{base} WHERE {col} >= %(start)s AND {col} < %(end)s ORDER BY {col}").format(
        base=base, col=sql.Identifier(watermark)
    )


def extract_table(
    table: str,
    *,
    batch_id: str,
    window_start: datetime | None = None,
    window_end: datetime | None = None,
    force: bool = False,
) -> list[str]:
    """Extract one table to the lake and return the S3 keys written (or reused).

    Pass both window_start and window_end (timezone-aware) for an incremental
    extract, or neither for a full extract.
    """
    if table not in settings.SUPABASE_TABLES:
        raise ValueError(f"Unknown Supabase table {table!r}")
    if (window_start is None) != (window_end is None):
        raise ValueError("Pass both window_start and window_end, or neither")
    if window_start is not None and (window_start.tzinfo is None or window_end.tzinfo is None):
        raise ValueError("window_start and window_end must be timezone-aware")
    batch_id = lake.validate_batch_id(batch_id)

    prefix = _window_prefix(table, window_start, window_end, batch_id)
    existing = lake.list_keys(prefix)
    if existing and not force:
        log.info("Reusing %d existing file(s) under %s", len(existing), prefix)
        return existing
    if existing:
        lake.s3_client().delete_objects(
            Bucket=settings.RAW_LAKE_BUCKET,
            Delete={"Objects": [{"Key": key} for key in existing]},
        )

    watermark = settings.SUPABASE_TABLES[table]
    incremental = window_start is not None
    source = f"supabase:{settings.SUPABASE_SCHEMA}.{table}"
    extracted_at = lake.utc_now()
    keys: list[str] = []

    with get_connection() as conn:
        # Named (server-side) cursor streams rows instead of loading the whole table.
        with conn.cursor(name=f"extract_{table}") as cursor:
            cursor.execute(
                _query(table, watermark, incremental),
                {"start": window_start, "end": window_end} if incremental else None,
            )
            part = 0
            while rows := cursor.fetchmany(settings.SUPABASE_BATCH_SIZE):
                records = [{k: _to_arrow_value(v) for k, v in row.items()} for row in rows]
                arrow_table = lake.add_metadata(
                    pa.Table.from_pylist(records),
                    source=source,
                    batch_id=batch_id,
                    extracted_at=extracted_at,
                )
                keys.append(lake.write_parquet(arrow_table, f"{prefix}part-{part:05d}.parquet"))
                part += 1

    if not keys:
        log.info("No rows in %s for this window; nothing written", table)
    return keys
