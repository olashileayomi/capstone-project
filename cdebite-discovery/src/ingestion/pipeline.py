"""Extract-and-load entry points, one per source.

Airflow tasks call these functions (or the CLI below). Each one extracts a
single entity to the raw lake and loads the resulting files into Snowflake
RAW, and is safe to retry: extracts reuse lake files already written for the
same window or batch, and Snowflake skips files it has already loaded.

CLI examples (run from the cdebite-discovery folder):

    # Supabase: incremental window (Airflow passes its data interval)
    python -m src.ingestion.pipeline supabase orders \\
        --start 2026-10-01T00:00:00+00:00 --end 2026-10-02T00:00:00+00:00 --batch-id manual__1

    # Supabase: full table
    python -m src.ingestion.pipeline supabase orders --batch-id manual__1

    # S3 events: the given day plus the lookback window, or every partition
    python -m src.ingestion.pipeline s3 app_events --date 2026-10-31 --batch-id manual__1
    python -m src.ingestion.pipeline s3 app_events --all --batch-id manual__1

    # Google Sheets: full snapshot
    python -m src.ingestion.pipeline gsheets support_refunds_disputes --batch-id manual__1
"""

import argparse
import logging
from datetime import UTC, date, datetime

from src.ingestion import gsheets, s3_events, settings, supabase
from src.ingestion.snowflake_loader import load_files

log = logging.getLogger(__name__)


def run_supabase(
    table: str,
    *,
    batch_id: str,
    window_start: datetime | None = None,
    window_end: datetime | None = None,
    force: bool = False,
) -> int:
    keys = supabase.extract_table(
        table, batch_id=batch_id, window_start=window_start, window_end=window_end, force=force
    )
    return load_files("supabase", table, keys, batch_id=batch_id)


def run_s3_events(
    entity: str,
    *,
    batch_id: str,
    logical_date: date | None = None,
    lookback_days: int | None = None,
    backfill_all: bool = False,
    force: bool = False,
) -> int:
    keys = s3_events.extract_entity(
        entity,
        batch_id=batch_id,
        logical_date=logical_date,
        lookback_days=lookback_days,
        backfill_all=backfill_all,
        force=force,
    )
    return load_files("s3", entity, keys, batch_id=batch_id)


def run_gsheet(entity: str, *, batch_id: str, force: bool = False) -> int:
    keys = gsheets.extract_sheet(entity, batch_id=batch_id, force=force)
    return load_files("gsheets", entity, keys, batch_id=batch_id)


def _aware(value: str) -> datetime:
    parsed = datetime.fromisoformat(value)
    return parsed if parsed.tzinfo else parsed.replace(tzinfo=UTC)


def main(argv: list[str] | None = None) -> None:
    parser = argparse.ArgumentParser(description="Extract a source entity and load it into Snowflake RAW")
    parser.add_argument("--batch-id", default=f"manual__{datetime.now(UTC):%Y%m%dT%H%M%S}")
    parser.add_argument("--force", action="store_true", help="re-extract even if lake files exist")
    sub = parser.add_subparsers(dest="source", required=True)

    p_supabase = sub.add_parser("supabase")
    p_supabase.add_argument("table", choices=sorted(settings.SUPABASE_TABLES))
    p_supabase.add_argument("--start", type=_aware, help="window start (ISO); omit for a full load")
    p_supabase.add_argument("--end", type=_aware, help="window end (ISO, exclusive)")

    p_s3 = sub.add_parser("s3")
    p_s3.add_argument("entity", choices=settings.S3_EVENT_ENTITIES)
    group = p_s3.add_mutually_exclusive_group(required=True)
    group.add_argument("--date", type=date.fromisoformat, help="logical date (YYYY-MM-DD)")
    group.add_argument("--all", action="store_true", help="every partition in the source")
    p_s3.add_argument("--lookback-days", type=int)

    p_gsheets = sub.add_parser("gsheets")
    p_gsheets.add_argument("entity", choices=[sheet.entity for sheet in settings.GSHEETS])

    args = parser.parse_args(argv)
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")

    if args.source == "supabase":
        rows = run_supabase(args.table, batch_id=args.batch_id, window_start=args.start,
                            window_end=args.end, force=args.force)
    elif args.source == "s3":
        rows = run_s3_events(args.entity, batch_id=args.batch_id, logical_date=args.date,
                             lookback_days=args.lookback_days, backfill_all=args.all,
                             force=args.force)
    else:
        rows = run_gsheet(args.entity, batch_id=args.batch_id, force=args.force)
    log.info("Done: %d row(s) loaded", rows)


if __name__ == "__main__":
    main()
