"""Helpers for writing to the raw data lake (S3, Parquet).

Every file written to the lake carries the same metadata columns so a row can
always be traced back to where and when it was extracted:

    _extracted_at   UTC time the extract ran
    _source         where the row came from, e.g. supabase:cde_capstone_project.orders
    _batch_id       orchestrator run that produced the file

Source column names are normalised to snake_case so the keys inside the
Snowflake VARIANT are stable even if a source changes casing or spacing.
Values are not touched: cleaning happens in dbt.
"""

import io
import logging
import re
from datetime import UTC, datetime

import boto3
import pyarrow as pa
import pyarrow.parquet as pq
from botocore.config import Config
from botocore.exceptions import ClientError

from src.ingestion import settings

log = logging.getLogger(__name__)

_BATCH_ID_PATTERN = re.compile(r"^[A-Za-z0-9_:+.\-]{1,200}$")


def s3_client():
    """S3 client with adaptive retries for throttling and transient errors."""
    return boto3.client(
        "s3",
        region_name=settings.AWS_REGION,
        config=Config(retries={"max_attempts": 10, "mode": "adaptive"}),
    )


def validate_batch_id(batch_id: str) -> str:
    """Batch IDs end up in S3 keys and in SQL, so allow only safe characters."""
    if not _BATCH_ID_PATTERN.match(batch_id):
        raise ValueError(
            f"Invalid batch_id {batch_id!r}: use letters, digits and _ : + . - only"
        )
    return batch_id


def safe_key_part(value: str) -> str:
    """Make a value (such as a batch ID) safe to use in an S3 key or file name."""
    return re.sub(r"[^A-Za-z0-9_\-]", "_", value)


def normalize_column_name(name: str) -> str:
    """'Shift Start TS ' -> 'shift_start_ts'."""
    name = re.sub(r"[^0-9a-zA-Z]+", "_", str(name).strip()).strip("_").lower()
    return name or "unnamed"


def normalize_column_names(names: list[str]) -> list[str]:
    """Normalise names and keep them unique (a, a -> a, a_2)."""
    seen: dict[str, int] = {}
    result = []
    for raw in names:
        name = normalize_column_name(raw)
        seen[name] = seen.get(name, 0) + 1
        result.append(name if seen[name] == 1 else f"{name}_{seen[name]}")
    return result


def add_metadata(
    table: pa.Table, *, source: str, batch_id: str, extracted_at: datetime
) -> pa.Table:
    """Normalise column names and append the lake metadata columns."""
    table = table.rename_columns(normalize_column_names(table.column_names))
    n = table.num_rows
    return (
        table.append_column(
            "_extracted_at",
            pa.array([extracted_at] * n, type=pa.timestamp("us", tz="UTC")),
        )
        .append_column("_source", pa.array([source] * n, type=pa.string()))
        .append_column("_batch_id", pa.array([batch_id] * n, type=pa.string()))
    )


def utc_now() -> datetime:
    return datetime.now(UTC)


def write_parquet(table: pa.Table, key: str, *, metadata: dict[str, str] | None = None) -> str:
    """Write a table to the raw lake as Snappy Parquet and return its key.

    The file's _extracted_at is also stored as S3 metadata ("extracted-at").
    Together with the key it identifies this version of the file, which the
    Snowflake loader uses to avoid loading the same file twice.
    """
    metadata = dict(metadata or {})
    if "_extracted_at" in table.column_names and table.num_rows:
        metadata["extracted-at"] = table["_extracted_at"][0].as_py().isoformat()
    buffer = io.BytesIO()
    pq.write_table(table, buffer, compression="snappy")
    s3_client().put_object(
        Bucket=settings.RAW_LAKE_BUCKET,
        Key=key,
        Body=buffer.getvalue(),
        ContentType="application/vnd.apache.parquet",
        Metadata=metadata,
    )
    log.info("Wrote %s rows to s3://%s/%s", table.num_rows, settings.RAW_LAKE_BUCKET, key)
    return key


def object_metadata(key: str, bucket: str | None = None) -> dict[str, str] | None:
    """User metadata of an object, or None if it does not exist."""
    try:
        response = s3_client().head_object(Bucket=bucket or settings.RAW_LAKE_BUCKET, Key=key)
    except ClientError as error:
        if error.response["Error"]["Code"] in ("404", "NoSuchKey", "NotFound"):
            return None
        raise
    return response.get("Metadata", {})


def list_keys(prefix: str, bucket: str | None = None) -> list[str]:
    """All object keys under a prefix."""
    paginator = s3_client().get_paginator("list_objects_v2")
    keys = []
    for page in paginator.paginate(Bucket=bucket or settings.RAW_LAKE_BUCKET, Prefix=prefix):
        keys.extend(obj["Key"] for obj in page.get("Contents", []))
    return sorted(keys)
