"""Weekly snapshot of the four CDEBite Google Drive trackers.

The trackers are static, so a weekly snapshot is enough; trigger the DAG by
hand after anyone edits a sheet. Each run loads a new snapshot into RAW, and
the dbt staging models read only the latest one, which cdebite_daily rebuilds
on its next run.
"""

import pendulum
from airflow.sdk import dag, task

from src.ingestion import settings
from src.orchestration.dag_defaults import DEFAULT_ARGS, TAGS


@dag(
    dag_id="cdebite_gsheets_refresh",
    description="Weekly full snapshot of the Google Drive trackers into RAW",
    schedule="@weekly",
    start_date=pendulum.datetime(2026, 12, 1, tz="UTC"),
    catchup=False,
    max_active_runs=1,
    default_args=DEFAULT_ARGS,
    tags=[*TAGS, "weekly", "gsheets"],
    doc_md=__doc__,
)
def cdebite_gsheets_refresh():

    @task
    def load_sheet(entity: str, **context) -> int:
        from src.ingestion.pipeline import run_gsheet

        return run_gsheet(entity, batch_id=context["run_id"])

    load_sheet.expand(entity=[sheet.entity for sheet in settings.GSHEETS])


cdebite_gsheets_refresh()
