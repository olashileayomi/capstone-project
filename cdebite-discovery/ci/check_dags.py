"""DAG integrity check, run by CI inside the built Airflow image.

Fails if a DAG does not import, an expected DAG is missing, or a task has no
retries or no failure alert. Needs no database, Snowflake or AWS access.

    docker run --rm -e ALERT_EMAIL_TO=ci@example.com -v ./ci:/ci <image> \
        python /ci/check_dags.py
"""

import os
import sys

try:
    from airflow.dag_processing.dagbag import DagBag  # Airflow 3.x
except ImportError:  # pragma: no cover - older layout
    from airflow.models.dagbag import DagBag

DAG_FOLDER = os.getenv("DAG_FOLDER", "/opt/airflow/dags")
EXPECTED_DAGS = {"cdebite_daily", "cdebite_gsheets_refresh", "cdebite_full_backfill"}
# Tasks that deliberately do not retry (a retry cannot fix what they detect)
NO_RETRY_TASKS = {("cdebite_daily", "check_source_freshness")}


def main() -> int:
    bag = DagBag(dag_folder=DAG_FOLDER)
    problems: list[str] = []

    for path, error in bag.import_errors.items():
        problems.append(f"import error in {path}:\n{error}")

    missing = EXPECTED_DAGS - set(bag.dag_ids)
    if missing:
        problems.append(f"missing DAGs: {sorted(missing)}")

    # bag.dags, not bag.get_dag(): get_dag() queries the metadata database
    for dag_id, dag in sorted(bag.dags.items()):
        for task in dag.tasks:
            if not task.retries and (dag_id, task.task_id) not in NO_RETRY_TASKS:
                problems.append(f"{dag_id}.{task.task_id}: no retries")
            if not task.on_failure_callback:
                problems.append(f"{dag_id}.{task.task_id}: no failure alert")
        print(f"ok  {dag_id}: {len(dag.tasks)} tasks")

    for problem in problems:
        print(f"FAIL {problem}", file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
