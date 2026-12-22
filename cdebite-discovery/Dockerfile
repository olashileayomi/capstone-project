# CDEBite pipeline image: Airflow + ingestion code + DAGs + dbt project.
#
# Built locally by `docker compose build` and pushed to Docker Hub by CD.
# Holds no secrets: AWS credentials are mounted at run time and every other
# secret (Snowflake key, Supabase, Google) is read from AWS SSM.

ARG AIRFLOW_IMAGE=apache/airflow:3.3.2-python3.14
FROM ${AIRFLOW_IMAGE}

# --- Python packages for the ingestion code ----------------------------------
# Installing apache-airflow at its own version alongside the requirements stops
# pip from upgrading or downgrading Airflow itself.
COPY requirements-airflow.txt /tmp/requirements-airflow.txt
RUN pip install --no-cache-dir "apache-airflow==${AIRFLOW_VERSION}" \
        -r /tmp/requirements-airflow.txt

# --- dbt, in its own virtual environment -------------------------------------
# Kept apart from Airflow's environment so their dependencies never clash.
ARG DBT_VERSION=2.0.20
RUN python -m venv /home/airflow/dbt-venv \
    && /home/airflow/dbt-venv/bin/pip install --no-cache-dir "dbt==${DBT_VERSION}"

ENV PYTHONPATH=/opt/airflow/project \
    DBT_BIN=/home/airflow/dbt-venv/bin/dbt \
    DBT_PROJECT_DIR=/opt/airflow/dbt/cdebite_analytics

# --- Project code --------------------------------------------------------------
COPY --chown=airflow:root src /opt/airflow/project/src
COPY --chown=airflow:root airflow/dags /opt/airflow/dags
COPY --chown=airflow:root dbt/cdebite_analytics /opt/airflow/dbt/cdebite_analytics

# Install dbt packages (dbt_utils) at build time, so runs need no download.
# profiles.yml requires these variables; deps never connects to Snowflake,
# so placeholders are enough.
WORKDIR /opt/airflow/dbt/cdebite_analytics
RUN SNOWFLAKE_PRIVATE_KEY_PATH=/dev/null DBT_PRIVATE_KEY_PASSPHRASE=build \
        "${DBT_BIN}" deps --profiles-dir . \
    && chmod -R g+w /opt/airflow/dbt \
    # dbt keeps lock files in ~/.dbt. Containers run as AIRFLOW_UID (group 0),
    # not as the airflow user that created it here, so it must be group-writable.
    && mkdir -p /home/airflow/.dbt \
    && chmod -R g+rwX /home/airflow/.dbt

WORKDIR /opt/airflow
