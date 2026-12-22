"""Run dbt commands from Airflow tasks.

dbt connects to Snowflake with key-pair authentication. The key and its
passphrase are read from SSM at run time (the same parameters the ingestion
code uses), written to a private temporary file for the duration of the
command and deleted afterwards, so no Snowflake secret lives in the image,
the repository or Airflow.
"""

import logging
import os
import subprocess
import tempfile

import boto3

from src.config.snowflake_auth import SSM_PRIVATE_KEY, SSM_PRIVATE_KEY_PASSPHRASE
from src.ingestion import settings

log = logging.getLogger(__name__)

DBT_BIN = os.getenv("DBT_BIN", "dbt")
DBT_PROJECT_DIR = os.getenv("DBT_PROJECT_DIR", "/opt/airflow/dbt/cdebite_analytics")


def _snowflake_key() -> tuple[str, str]:
    ssm = boto3.client("ssm", region_name=settings.AWS_REGION)
    response = ssm.get_parameters(
        Names=[SSM_PRIVATE_KEY, SSM_PRIVATE_KEY_PASSPHRASE], WithDecryption=True
    )
    values = {item["Name"]: item["Value"] for item in response["Parameters"]}
    if len(values) != 2:
        raise RuntimeError("Could not read the Snowflake key and passphrase from SSM")
    return values[SSM_PRIVATE_KEY], values[SSM_PRIVATE_KEY_PASSPHRASE]


def run_dbt(args: list[str]) -> None:
    """Run `dbt <args>` against the project; raise if dbt exits non-zero."""
    private_key, passphrase = _snowflake_key()
    fd, key_path = tempfile.mkstemp(suffix=".p8")
    try:
        os.write(fd, private_key.encode())
        os.close(fd)
        os.chmod(key_path, 0o600)
        env = dict(
            os.environ,
            SNOWFLAKE_PRIVATE_KEY_PATH=key_path,
            DBT_PRIVATE_KEY_PASSPHRASE=passphrase,
        )
        # --no-manage-state: never depend on a dbt Platform sign-in (dbt State)
        command = [DBT_BIN, *args, "--no-manage-state",
                   "--project-dir", DBT_PROJECT_DIR,
                   "--profiles-dir", DBT_PROJECT_DIR]
        log.info("Running: %s", " ".join(command))
        process = subprocess.Popen(
            command, cwd=DBT_PROJECT_DIR, env=env, text=True,
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        )
        for line in process.stdout:
            log.info(line.rstrip())
        if process.wait() != 0:
            raise RuntimeError(f"dbt {' '.join(args)} failed with exit code {process.returncode}")
    finally:
        os.remove(key_path)
