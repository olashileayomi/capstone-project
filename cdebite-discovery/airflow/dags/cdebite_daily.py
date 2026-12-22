"""Daily CDEBite pipeline: extract and load new data, then build and test dbt.

    Supabase (6 tables, the day's window)  ─┐    ┌─► source freshness (monitor)
                                            ├────┤
    S3 events (2 streams, day + lookback)  ─┘    └─► dbt staging ─► intermediate ─► marts

Source freshness is a monitor, not a gate: it runs beside the dbt builds, so
stale sources fail that task and send the alert email, while the warehouse
still rebuilds from the data RAW already holds.

Incremental and idempotent:
- Supabase loads only rows whose updated_at (or created_at) falls in the
  run's data interval. Re-running a day reuses the same lake files, and
  Snowflake RAW skips files it already holds.
- S3 re-checks the run's day plus S3_LOOKBACK_DAYS earlier days, copying
  only partitions that are new or changed (late-arriving data).
- The staging models for events and GPS pings are incremental in dbt.

Every task retries (see src/orchestration/dag_defaults.py) and emails on final failure.
max_active_runs=1 because two loads of one entity must not share the
Snowflake stage at the same time.
"""

from datetime import datetime, timedelta

import pendulum
from airflow.sdk import dag, task
from airflow.timetables.trigger import CronTriggerTimetable

from src.ingestion import settings
from src.orchestration.dag_defaults import DEFAULT_ARGS, TAGS


def _window(context) -> tuple[datetime, datetime]:
    """The run's data interval; manual runs without one take the previous UTC day."""
    start, end = context.get("data_interval_start"), context.get("data_interval_end")
    if start is None or end is None or start >= end:
        end = pendulum.now("UTC").start_of("day")
        start = end - timedelta(days=1)
    return start, end


@dag(
    dag_id="cdebite_daily",
    description="Daily incremental extract/load of Supabase and S3 events, then dbt build",
    # Runs at 00:00 UTC and covers the previous day. The explicit one-day
    # interval matters: in Airflow 3 a plain "@daily" gives a zero-length
    # data interval, which would make every Supabase window empty.
    schedule=CronTriggerTimetable("0 0 * * *", timezone="UTC", interval=timedelta(days=1)),
    start_date=pendulum.datetime(2026, 12, 1, tz="UTC"),
    catchup=False,
    max_active_runs=1,
    default_args=DEFAULT_ARGS,
    tags=[*TAGS, "daily"],
    doc_md=__doc__,
)
def cdebite_daily():

    @task(max_active_tis_per_dag=3)
    def load_supabase_table(table: str, **context) -> int:
        from src.ingestion.pipeline import run_supabase

        start, end = _window(context)
        return run_supabase(table, batch_id=context["run_id"], window_start=start, window_end=end)

    @task
    def load_s3_stream(entity: str, **context) -> int:
        from src.ingestion.pipeline import run_s3_events

        start, _ = _window(context)
        return run_s3_events(entity, batch_id=context["run_id"], logical_date=start.date())

    # No retries: stale data does not fix itself within minutes, so retrying
    # would only delay the alert.
    @task(retries=0)
    def check_source_freshness() -> None:
        """Fail (and alert) if a source has not been loaded recently enough."""
        from src.orchestration.dbt_runner import run_dbt

        run_dbt(["source", "freshness"])

    @task
    def dbt_build_staging() -> None:
        from src.orchestration.dbt_runner import run_dbt

        run_dbt(["build", "--select", "staging"])

    @task
    def dbt_build_intermediate() -> None:
        from src.orchestration.dbt_runner import run_dbt

        run_dbt(["build", "--select", "intermediate"])

    @task
    def dbt_build_marts() -> None:
        from src.orchestration.dbt_runner import run_dbt

        run_dbt(["build", "--select", "marts"])

    loads = [
        load_supabase_table.expand(table=list(settings.SUPABASE_TABLES)),
        load_s3_stream.expand(entity=list(settings.S3_EVENT_ENTITIES)),
    ]
    loads >> check_source_freshness()
    loads >> dbt_build_staging() >> dbt_build_intermediate() >> dbt_build_marts()


cdebite_daily()
