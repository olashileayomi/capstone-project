"""Manual full backfill: reload every source entity, then rebuild all of dbt.

Use for a first load, after a long outage, or to rebuild from scratch.
- Supabase: full extract of all 6 tables.
- S3 events: every partition in the source bucket (unchanged ones are skipped).
- Google Drive: a fresh snapshot of all 4 trackers.
- dbt: `build --full-refresh`, so the incremental models are rebuilt too.

Safe to re-run: lake files are reused and RAW skips files it already holds.
"""

import pendulum
from airflow.sdk import dag, task

from src.ingestion import settings
from src.orchestration.dag_defaults import DEFAULT_ARGS, TAGS


@dag(
    dag_id="cdebite_full_backfill",
    description="Manual full reload of all sources, then dbt build --full-refresh",
    schedule=None,
    start_date=pendulum.datetime(2026, 12, 1, tz="UTC"),
    catchup=False,
    max_active_runs=1,
    default_args={**DEFAULT_ARGS, "execution_timeout": pendulum.duration(hours=3)},
    tags=[*TAGS, "manual", "backfill"],
    doc_md=__doc__,
)
def cdebite_full_backfill():

    @task(max_active_tis_per_dag=3)
    def load_supabase_table_full(table: str, **context) -> int:
        from src.ingestion.pipeline import run_supabase

        return run_supabase(table, batch_id=context["run_id"])

    @task
    def load_s3_stream_all(entity: str, **context) -> int:
        from src.ingestion.pipeline import run_s3_events

        return run_s3_events(entity, batch_id=context["run_id"], backfill_all=True)

    @task
    def load_sheet(entity: str, **context) -> int:
        from src.ingestion.pipeline import run_gsheet

        return run_gsheet(entity, batch_id=context["run_id"])

    @task
    def dbt_build_full_refresh() -> None:
        from src.orchestration.dbt_runner import run_dbt

        run_dbt(["build", "--full-refresh"])

    loads = [
        load_supabase_table_full.expand(table=list(settings.SUPABASE_TABLES)),
        load_s3_stream_all.expand(entity=list(settings.S3_EVENT_ENTITIES)),
        load_sheet.expand(entity=[sheet.entity for sheet in settings.GSHEETS]),
    ]
    loads >> dbt_build_full_refresh()


cdebite_full_backfill()
