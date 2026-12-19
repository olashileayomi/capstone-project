"""Extract the CDEBite Google Drive trackers to the raw lake.

The trackers are static, so each run takes a full snapshot of every sheet.
Files are read through the Google Drive API with the service account stored
in SSM. Both uploaded .xlsx files and native Google Sheets are supported
(native Sheets are exported as .xlsx first).

Every cell is kept as text exactly as it appears in the sheet, so mixed date
formats, stray whitespace and odd IDs reach dbt untouched. Only the first
worksheet of each file is read.

Lake layout:
    gsheets/<entity>/batch=<batch_id>/<entity>.parquet

Re-running the same batch reuses the snapshot already in the lake (unless
force=True), so Snowflake does not load the same batch twice.
"""

import io
import logging
from datetime import date, datetime, time

import pyarrow as pa
from googleapiclient.http import MediaIoBaseDownload
from openpyxl import load_workbook

from src.config.google_drive_auth import get_google_drive_service
from src.ingestion import lake, settings

log = logging.getLogger(__name__)

_NATIVE_SHEET = "application/vnd.google-apps.spreadsheet"
_XLSX = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"


def _download(service, file_id: str) -> tuple[str, bytes]:
    meta = service.files().get(fileId=file_id, fields="name, mimeType").execute()
    if meta["mimeType"] == _NATIVE_SHEET:
        request = service.files().export_media(fileId=file_id, mimeType=_XLSX)
    else:
        request = service.files().get_media(fileId=file_id)

    buffer = io.BytesIO()
    downloader = MediaIoBaseDownload(buffer, request)
    done = False
    while not done:
        _, done = downloader.next_chunk(num_retries=5)
    return meta["name"], buffer.getvalue()


def _cell_to_text(value) -> str | None:
    """Text form of a cell; Excel date cells become ISO strings."""
    if value is None:
        return None
    if isinstance(value, (datetime, date, time)):
        return value.isoformat(sep=" ") if isinstance(value, datetime) else value.isoformat()
    if isinstance(value, float) and value.is_integer():
        return str(int(value))
    return str(value)


def _sheet_to_table(content: bytes) -> pa.Table:
    workbook = load_workbook(io.BytesIO(content), read_only=True, data_only=True)
    try:
        rows = workbook.worksheets[0].iter_rows(values_only=True)
        header = next(rows, None)
        if header is None:
            return pa.table({})
        columns = [str(name) if name is not None else "" for name in header]
        data: list[list[str | None]] = [[] for _ in columns]
        for row in rows:
            if row is None or all(cell is None for cell in row):
                continue  # skip fully blank rows
            for i in range(len(columns)):
                data[i].append(_cell_to_text(row[i] if i < len(row) else None))
    finally:
        workbook.close()
    return pa.table(
        {f"__col{i}": pa.array(values, type=pa.string()) for i, values in enumerate(data)}
    ).rename_columns(columns)


def extract_sheet(entity: str, *, batch_id: str, force: bool = False) -> list[str]:
    """Snapshot one tracker to the lake; return the S3 key written (or reused)."""
    sheet = next((s for s in settings.GSHEETS if s.entity == entity), None)
    if sheet is None:
        raise ValueError(f"Unknown Google Sheet entity {entity!r}")
    batch_id = lake.validate_batch_id(batch_id)

    key = f"gsheets/{entity}/batch={lake.safe_key_part(batch_id)}/{entity}.parquet"
    if lake.object_metadata(key) is not None and not force:
        log.info("Reusing existing snapshot %s", key)
        return [key]

    name, content = _download(get_google_drive_service(), sheet.file_id)
    table = lake.add_metadata(
        _sheet_to_table(content),
        source=f"gdrive:{sheet.file_id}:{name}",
        batch_id=batch_id,
        extracted_at=lake.utc_now(),
    )
    return [lake.write_parquet(table, key, metadata={"drive-file-id": sheet.file_id})]
