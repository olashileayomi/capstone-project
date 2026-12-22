"""Settings shared by the CDEBite DAGs.

Lives in the src package, not in the DAG folder: Airflow 3 does not put the
DAG folder on the import path, while /opt/airflow/project (src) is on it.
"""

from datetime import timedelta

from src.orchestration.alerts import failure_notifier

OWNER = "cdebite-data-engineering"

DEFAULT_ARGS = {
    "owner": OWNER,
    # Retries with growing gaps absorb short outages (network, Snowflake,
    # Google API rate limits). Every task is idempotent, so a retry is safe.
    "retries": 3,
    "retry_delay": timedelta(minutes=2),
    "retry_exponential_backoff": True,
    "max_retry_delay": timedelta(minutes=20),
    "execution_timeout": timedelta(hours=1),
    # Email once the last retry has failed (see src/orchestration/alerts.py).
    "on_failure_callback": failure_notifier(),
}

TAGS = ["cdebite"]
