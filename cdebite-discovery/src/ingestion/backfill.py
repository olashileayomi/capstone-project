"""Full backfill: extract every entity from every source and load it into RAW.

    Supabase      6 tables, full extract (no window)
    S3 events     2 streams, every partition in the source bucket
    Google Drive  4 trackers, full snapshot

All 12 entities share one batch ID. A failing entity is logged and the rest
still run; the command exits non-zero if anything failed, so it can be
re-run safely: work already done is reused (lake files) or skipped (files
already in RAW).

Run from the cdebite-discovery folder:

    python -m src.ingestion.backfill
    python -m src.ingestion.backfill --only supabase gsheets
    python -m src.ingestion.backfill --batch-id backfill__20261219
"""

import argparse
import logging
import sys
from collections.abc import Callable
from datetime import UTC, datetime

from src.ingestion import pipeline, settings

log = logging.getLogger(__name__)

SOURCES = ("supabase", "s3", "gsheets")


def _jobs(batch_id: str, sources: tuple[str, ...]) -> list[tuple[str, Callable[[], int]]]:
    jobs: list[tuple[str, Callable[[], int]]] = []
    if "supabase" in sources:
        for table in settings.SUPABASE_TABLES:
            jobs.append((f"supabase.{table}",
                         lambda t=table: pipeline.run_supabase(t, batch_id=batch_id)))
    if "s3" in sources:
        for entity in settings.S3_EVENT_ENTITIES:
            jobs.append((f"s3.{entity}",
                         lambda e=entity: pipeline.run_s3_events(e, batch_id=batch_id,
                                                                 backfill_all=True)))
    if "gsheets" in sources:
        for sheet in settings.GSHEETS:
            jobs.append((f"gsheets.{sheet.entity}",
                         lambda e=sheet.entity: pipeline.run_gsheet(e, batch_id=batch_id)))
    return jobs


def run_backfill(batch_id: str, sources: tuple[str, ...] = SOURCES) -> dict[str, int | Exception]:
    """Run every job; return entity -> rows loaded, or the exception it raised."""
    results: dict[str, int | Exception] = {}
    for name, job in _jobs(batch_id, sources):
        log.info("=== %s", name)
        try:
            results[name] = job()
        except Exception as error:  # keep going; report at the end
            log.exception("%s failed", name)
            results[name] = error
    return results


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Backfill all CDEBite sources into Snowflake RAW")
    parser.add_argument("--batch-id", default=f"backfill__{datetime.now(UTC):%Y%m%dT%H%M%S}")
    parser.add_argument("--only", nargs="+", choices=SOURCES, default=list(SOURCES),
                        help="limit the backfill to these sources")
    args = parser.parse_args(argv)
    logging.basicConfig(level=logging.INFO,
                        format="%(asctime)s %(levelname)s %(name)s: %(message)s")
    for noisy in ("botocore", "urllib3", "snowflake", "googleapiclient"):
        logging.getLogger(noisy).setLevel(logging.WARNING)

    results = run_backfill(args.batch_id, tuple(args.only))

    log.info("=== Summary for batch %s", args.batch_id)
    for name, result in results.items():
        if isinstance(result, Exception):
            log.error("FAILED  %-45s %s", name, result)
        else:
            log.info("OK      %-45s %s row(s) loaded", name, result)
    return 1 if any(isinstance(r, Exception) for r in results.values()) else 0


if __name__ == "__main__":
    sys.exit(main())
