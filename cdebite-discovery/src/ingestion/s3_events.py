"""Copy the CDEBite event streams (app_events, driver_gps_pings) to the raw lake.

The source bucket is partitioned by day:
    s3://<source bucket>/<prefix>/<entity>/year=YYYY/month=MM/day=DD/part-000.snappy.parquet

Each partition is read, given the lake metadata columns and written to the
same partition path in our lake:
    s3/<entity>/year=YYYY/month=MM/day=DD/part-000.parquet

Partitions can arrive late or be re-delivered, so every run re-checks the last
S3_LOOKBACK_DAYS days. The source ETag is stored on each lake object, and a
partition whose ETag has not changed is skipped. Re-running is therefore safe
and cheap.
"""

import io
import logging
import re
from datetime import date, timedelta

import pyarrow.parquet as pq

from src.ingestion import lake, settings

log = logging.getLogger(__name__)

_PARTITION = re.compile(r"year=(\d{4})/month=(\d{1,2})/day=(\d{1,2})/")


def _partition_date(key: str) -> date | None:
    match = _PARTITION.search(key)
    if not match:
        return None
    year, month, day = (int(part) for part in match.groups())
    return date(year, month, day)


def _list_source_objects(entity: str) -> list[dict]:
    paginator = lake.s3_client().get_paginator("list_objects_v2")
    objects = []
    for page in paginator.paginate(
        Bucket=settings.SOURCE_EVENTS_BUCKET,
        Prefix=f"{settings.SOURCE_EVENTS_PREFIX}/{entity}/",
    ):
        objects.extend(
            obj for obj in page.get("Contents", []) if obj["Key"].endswith(".parquet")
        )
    return objects


def _lake_key(entity: str, source_key: str) -> str:
    partition = _PARTITION.search(source_key).group(0)
    filename = source_key.rsplit("/", 1)[-1].replace(".snappy.parquet", ".parquet")
    return f"s3/{entity}/{partition}{filename}"


def extract_entity(
    entity: str,
    *,
    batch_id: str,
    logical_date: date | None = None,
    lookback_days: int | None = None,
    backfill_all: bool = False,
    force: bool = False,
) -> list[str]:
    """Copy new or changed partitions of one event stream; return the lake keys in scope.

    With backfill_all, every partition in the source is considered. Otherwise
    the partitions from logical_date - lookback_days to logical_date.
    Returned keys include unchanged partitions, so the loader can pass them to
    COPY INTO; Snowflake skips files it has already loaded.
    """
    if entity not in settings.S3_EVENT_ENTITIES:
        raise ValueError(f"Unknown event entity {entity!r}")
    if not backfill_all and logical_date is None:
        raise ValueError("Pass logical_date, or backfill_all=True")
    batch_id = lake.validate_batch_id(batch_id)
    lookback = settings.S3_LOOKBACK_DAYS if lookback_days is None else lookback_days

    s3 = lake.s3_client()
    extracted_at = lake.utc_now()
    keys: list[str] = []
    copied = skipped = 0

    for obj in _list_source_objects(entity):
        partition_date = _partition_date(obj["Key"])
        if partition_date is None:
            log.warning("Skipping object outside a year/month/day partition: %s", obj["Key"])
            continue
        if not backfill_all and not (
            logical_date - timedelta(days=lookback) <= partition_date <= logical_date
        ):
            continue

        lake_key = _lake_key(entity, obj["Key"])
        source_etag = obj["ETag"].strip('"')
        existing = lake.object_metadata(lake_key)
        if existing and existing.get("source-etag") == source_etag and not force:
            skipped += 1
            keys.append(lake_key)
            continue

        body = s3.get_object(Bucket=settings.SOURCE_EVENTS_BUCKET, Key=obj["Key"])["Body"].read()
        table = lake.add_metadata(
            pq.read_table(io.BytesIO(body)),
            source=f"s3://{settings.SOURCE_EVENTS_BUCKET}/{obj['Key']}",
            batch_id=batch_id,
            extracted_at=extracted_at,
        )
        lake.write_parquet(
            table,
            lake_key,
            metadata={"source-etag": source_etag, "source-key": obj["Key"]},
        )
        copied += 1
        keys.append(lake_key)

    log.info("%s: %d partition(s) copied, %d unchanged", entity, copied, skipped)
    return keys
