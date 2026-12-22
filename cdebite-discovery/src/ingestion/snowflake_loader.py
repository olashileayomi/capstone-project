"""Load raw-lake Parquet files into the Snowflake RAW tables.

Snowflake cannot read our S3 bucket directly (no IAM role is available for a
storage integration), so files are moved through the internal stage:

    S3 lake --download--> local temp dir --PUT--> @RAW.RAW_STAGE --COPY INTO--> RAW.<TABLE>

Each Parquet row is stored whole in the RECORD VARIANT column, next to load
metadata. Files keep their lake path inside the stage, so _SOURCE_FILE shows
exactly which lake object a row came from.

Idempotency: Snowflake's own load history cannot be relied on here, because
every PUT re-encrypts the file and Snowflake then sees it as a new file. So
before loading, the loader asks RAW which lake files are already there: a
file counts as loaded when RAW has rows with its _SOURCE_FILE and the same
_extracted_at it was written with (S3 metadata "extracted-at"). A rewritten
lake file (for example a re-delivered S3 partition) has a new _extracted_at
and is loaded again; staging keeps the latest version. Staged files are
removed after every load.
"""

import logging
import tempfile
from datetime import datetime
from pathlib import Path

import snowflake.connector

from src.config.snowflake_auth import get_private_key_bytes
from src.ingestion import lake, settings

log = logging.getLogger(__name__)

_COPY_FILES_LIMIT = 1000  # COPY INTO accepts at most 1000 names in FILES


def get_connection() -> snowflake.connector.SnowflakeConnection:
    """Connect as the ingestion service user with key-pair authentication."""
    return snowflake.connector.connect(
        account=settings.SNOWFLAKE_ACCOUNT,
        user=settings.SNOWFLAKE_USER,
        role=settings.SNOWFLAKE_ROLE,
        warehouse=settings.SNOWFLAKE_WAREHOUSE,
        database=settings.SNOWFLAKE_DATABASE,
        schema=settings.SNOWFLAKE_SCHEMA,
        authenticator="SNOWFLAKE_JWT",
        private_key=get_private_key_bytes(),
        # UTC so _LOADED_AT and timestamps read from Parquet are stored in UTC
        session_parameters={"QUERY_TAG": "cdebite_ingestion", "TIMEZONE": "UTC"},
    )


def _copy_sql(table: str, entity_dir: str, files: list[str], batch_id: str) -> str:
    file_list = ", ".join(f"'{name}'" for name in files)
    return f"""
        COPY INTO {settings.SNOWFLAKE_SCHEMA}.{table}
            (RECORD, _SOURCE_FILE, _FILE_ROW_NUMBER, _LOADED_AT, _BATCH_ID)
        FROM (
            SELECT $1, METADATA$FILENAME, METADATA$FILE_ROW_NUMBER,
                   CURRENT_TIMESTAMP(), '{batch_id}'
            FROM @{settings.SNOWFLAKE_STAGE}/{entity_dir}
        )
        FILES = ({file_list})
        FILE_FORMAT = (FORMAT_NAME = '{settings.SNOWFLAKE_FILE_FORMAT}')
        PURGE = TRUE
    """


def _already_loaded(cursor, table: str, keys: list[str]) -> set[str]:
    """Lake keys whose current version is already in RAW.<table>."""
    versions: dict[str, datetime | None] = {}
    for key in keys:
        metadata = lake.object_metadata(key)
        if metadata is None:
            raise FileNotFoundError(f"s3://{settings.RAW_LAKE_BUCKET}/{key} does not exist")
        extracted_at = metadata.get("extracted-at")
        versions[key] = datetime.fromisoformat(extracted_at) if extracted_at else None

    loaded: dict[str, set[datetime]] = {}
    for i in range(0, len(keys), _COPY_FILES_LIMIT):
        chunk = keys[i : i + _COPY_FILES_LIMIT]
        placeholders = ", ".join(["%s"] * len(chunk))
        cursor.execute(
            f"""
            SELECT DISTINCT _SOURCE_FILE, RECORD:"_extracted_at"::TIMESTAMP_TZ
            FROM {settings.SNOWFLAKE_SCHEMA}.{table}
            WHERE _SOURCE_FILE IN ({placeholders})
            """,
            chunk,
        )
        for source_file, extracted_at in cursor.fetchall():
            loaded.setdefault(source_file, set()).add(extracted_at)

    # A file without "extracted-at" metadata counts as loaded if its key is in RAW.
    return {
        key
        for key, version in versions.items()
        if key in loaded and (version is None or version in loaded[key])
    }


def load_files(source: str, entity: str, keys: list[str], *, batch_id: str) -> int:
    """Load lake files for one entity into RAW.<SOURCE>__<ENTITY>; return rows loaded."""
    batch_id = lake.validate_batch_id(batch_id)
    table = settings.raw_table_name(source, entity)
    entity_dir = f"{source}/{entity}/"
    if not keys:
        log.info("%s: no files to load", table)
        return 0
    for key in keys:
        if not key.startswith(entity_dir) or "'" in key:
            raise ValueError(f"Lake key {key!r} is not under {entity_dir}")

    s3 = lake.s3_client()
    rows_loaded = 0
    with tempfile.TemporaryDirectory(prefix="cdebite_load_") as tmp, get_connection() as conn:
        cursor = conn.cursor()
        skipped = _already_loaded(cursor, table, keys)
        if skipped:
            log.info("%s: %d file(s) already loaded, skipping: %s", table, len(skipped),
                     sorted(skipped))
        keys = [key for key in keys if key not in skipped]
        if not keys:
            cursor.close()
            log.info("%s: nothing new to load", table)
            return 0
        try:
            # 1. Download each lake file and PUT it to the stage under its lake path.
            for key in keys:
                local_path = Path(tmp) / key
                local_path.parent.mkdir(parents=True, exist_ok=True)
                s3.download_file(settings.RAW_LAKE_BUCKET, key, str(local_path))
                stage_dir = key.rsplit("/", 1)[0]
                cursor.execute(
                    f"PUT 'file://{local_path.as_posix()}' "
                    f"'@{settings.SNOWFLAKE_STAGE}/{stage_dir}/' "
                    "AUTO_COMPRESS = FALSE OVERWRITE = TRUE"
                )

            # 2. COPY INTO the RAW table; paths in FILES are relative to entity_dir.
            relative = [key[len(entity_dir):] for key in keys]
            for i in range(0, len(relative), _COPY_FILES_LIMIT):
                chunk = relative[i : i + _COPY_FILES_LIMIT]
                cursor.execute(_copy_sql(table, entity_dir, chunk, batch_id))
                columns = [col[0].lower() for col in cursor.description]
                for row in cursor.fetchall():
                    result = dict(zip(columns, row, strict=True))
                    if "rows_loaded" in result:
                        rows_loaded += int(result["rows_loaded"] or 0)
                        log.info("%s: %s %s (%s rows)", table, result.get("status"),
                                 result.get("file"), result.get("rows_loaded"))
                    else:
                        log.info("%s: %s", table, result)  # e.g. all files already loaded
        finally:
            # 3. Leave the stage clean: PURGE removes loaded files, this also
            #    removes files COPY skipped because they were loaded before.
            for key in keys:
                cursor.execute(f"REMOVE '@{settings.SNOWFLAKE_STAGE}/{key}'")
            cursor.close()

    log.info("%s: %d row(s) loaded from %d file(s)", table, rows_loaded, len(keys))
    return rows_loaded
