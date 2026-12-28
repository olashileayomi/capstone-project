# CDEBite data platform

An end-to-end data platform for **CDEBite**, a food-delivery business. It
pulls data from three kinds of source into an S3 data lake, loads it into
Snowflake, and models it with dbt into a star schema that answers four
business questions. Apache Airflow runs the whole pipeline in Docker, and all
the infrastructure is defined in Terraform.

## Business questions and where they are answered

| Question | Answered by |
|---|---|
| **What is each order's net contribution margin?** | `fct_orders.net_contribution_margin`: commission + delivery fee − promo cost − courier cost − refunds |
| **What causes delivery delays?** | `fct_orders.is_late` and `primary_delay_reason`; `fct_courier_shifts` for shift coverage |
| **Which promotions drive repeat orders, and where do users drop off in the app?** | `dim_promotions`, `fct_orders.has_full_price_repeat_in_window`; `fct_app_sessions` funnel steps |
| **How reliable is the data?** | dbt tests on every layer, source-freshness monitoring in Airflow, and cleaning rules documented in the [dbt README](cdebite-discovery/dbt/cdebite_analytics/README.md) |

Findings from the October 2026 data are under [Insights](#insights).

## Architecture

![CDEBite data architecture: sources, S3 raw lake, Snowflake layers built with dbt, orchestrated by Airflow in a Docker image, provisioned with Terraform, and serving BI, ML and downstream tools](docs/images/cde-bite-data-architecture.png)

The drawing shows the whole platform:
- **Sources** on the left.
- **Extraction and load** into the S3 raw lake.
- **The Snowflake layers (transformation and serve) built by dbt:** RAW, staging, intermediate and marts.
- **Around the pipeline:** Airflow orchestrates it from inside the Docker
  Hub image, and Terraform provisions the infrastructure.
- **The intended consumers** on the right: BI dashboards, ML models and
  other downstream tools. The marts are designed to serve them, but they are
  not built in this project.

### Pipeline flow

```mermaid
flowchart LR
    subgraph Sources
        PG[(Supabase Postgres<br/>6 tables)]
        EV[(S3 event lake<br/>app events, GPS pings)]
        GD[(Google Drive<br/>4 trackers)]
    end

    subgraph AWS
        LAKE[(S3 raw lake<br/>Parquet + load metadata)]
        SSM[[SSM Parameter Store<br/>all secrets]]
    end

    subgraph Snowflake[Snowflake · CDEBITE_DB]
        STAGE[RAW_STAGE<br/>internal stage]
        RAW[(RAW<br/>12 VARIANT tables)]
        STG[STAGING<br/>clean + type]
        INT[INTERMEDIATE<br/>business rules]
        MARTS[MARTS<br/>star schema]
    end

    subgraph Docker[Docker image on Docker Hub]
        AF{{Apache Airflow 3<br/>DAGs + ingestion code + dbt}}
    end

    PG -- incremental --> LAKE
    EV -- copy changed partitions --> LAKE
    GD -- snapshot --> LAKE
    LAKE -- PUT --> STAGE -- COPY INTO --> RAW
    RAW --> STG --> INT --> MARTS
    AF -. orchestrates .-> LAKE
    AF -. dbt build + tests .-> MARTS
    SSM -. keys at run time .-> AF
```

**How data moves**

1. **Extract to the lake.** Python tasks write each source to the S3 raw lake
   as Parquet, adding `_extracted_at`, `_source` and `_batch_id` columns:
   - Supabase tables are read incrementally, by the run's time window.
   - Only new or changed S3 event partitions are copied, with a three-day
     lookback for late data.
   - Google Sheets are saved as full snapshots.
2. **Load to Snowflake RAW.** Each file is uploaded to an internal stage and
   loaded with `COPY INTO`. Every RAW table stores the whole source row as one
   `VARIANT`, plus the file name, row number, load time and Airflow run ID.
3. **Transform with dbt**, through three layers:
   - **Staging** cleans and types the data, and removes duplicates.
   - **Intermediate** applies the business rules.
   - **Marts** publish the dimensions and facts.

   Each layer runs its tests as part of `dbt build`.
4. **Orchestrate with Airflow.** One DAG runs it all daily, a second refreshes
   the sheets weekly, and a third, started by hand, reloads everything.

**Key design decisions**

| Decision | Why |
|---|---|
| **Internal stage, not an S3 storage integration** | Our AWS account cannot create IAM roles, which a storage integration needs. The loader already has S3 access, so it uploads files to Snowflake itself. No AWS credentials are stored in Snowflake. |
| **RAW as one `VARIANT` column per row** | New, renamed or retyped source columns never break a load, and RAW keeps exactly what arrived. dbt staging does all typing and cleaning. |
| **Pipeline secrets only in AWS SSM** | The Snowflake key, Supabase credentials and Google service account are read at run time, so none of them is in Git, the Docker image or the Terraform state. The local `.env`, which is git-ignored, holds only Airflow's own settings and the SMTP password for alerts. |
| **Freshness as a monitor, not a gate** | Stale sources fail the freshness task and send an email, but dbt still rebuilds the marts from the data already in RAW. |
| **LocalExecutor** | One machine needs no Celery, Redis or separate worker. This saves about 1 GB of memory. |

## Repository structure

```
capstone-project/
├── .github/workflows/
│   ├── ci.yml                    # lint + validate + test build (every PR and push to main)
│   └── cd.yml                    # build and push the image to Docker Hub (after CI on main)
├── docs/images/                  # architecture drawing used in this README
|__ README.me
|__ .gitignore
|
└── cdebite-discovery/
    ├── airflow/
    │   ├── dags/                 # cdebite_daily, cdebite_gsheets_refresh, cdebite_full_backfill
    │   ├── config/  plugins/     # mounted into the containers (airflow.cfg is git-ignored)
    │   └── logs/                 # task logs (git-ignored)
    ├── src/
    │   ├── config/               # credentials from SSM: Snowflake key, Supabase, Google
    │   ├── ingestion/            # extract (supabase.py, s3_events.py, gsheets.py), lake.py,
    │   │                         # snowflake_loader.py, pipeline.py, backfill.py, settings.py
    │   └── orchestration/        # DAG defaults, failure alerts, dbt runner
    ├── dbt/cdebite_analytics/    # dbt project: staging → intermediate → marts (own README)
    ├── terraform/                # bootstrap, raw lake bucket, Snowflake (own README)
    ├── ci/check_dags.py          # DAG integrity check run in CI
    ├── Dockerfile                # Airflow 3.3.2 + code + DAGs + dbt
    ├── docker-compose.yaml       # local Airflow stack
    ├── requirements-airflow.txt  # Python packages added to the Airflow image
    ├── .env.example              # template for the local .env (git-ignored)
    └── pyproject.toml            # local development environment (uv)
```

More detail:
- [dbt README](cdebite-discovery/dbt/cdebite_analytics/README.md): models,
  cleaning rules, the margin formula, delay reasons, business assumptions.
- [Terraform README](cdebite-discovery/terraform/README.md): every resource,
  roles and grants, and why the design is the way it is.

## Tools and why they were chosen

| Area | Tool | Why |
|---|---|---|
| Raw data lake | **Amazon S3** (Parquet) | Cheap, durable storage that keeps every extract, so any load can be replayed. Parquet keeps column types and compresses well. |
| Warehouse | **Snowflake** | Separate storage and compute, native semi-structured data (`VARIANT`), and an XS warehouse that suspends after 60 seconds idle. |
| Transformation | **dbt** (2.0, Fusion engine) | SQL models with tests and documentation, layered from staging to marts, with strict static analysis. |
| Orchestration | **Apache Airflow 3.3** | Schedules, dependencies, per-task retries, dynamic task mapping (one task per table, stream or sheet) and failure callbacks. |
| Containers | **Docker** and Docker Hub | One image holds Airflow, the ingestion code, the DAGs and dbt, so local runs and CI behave the same way. |
| Infrastructure | **Terraform** | AWS buckets and every Snowflake object (warehouse, database, schemas, stage, tables, roles, grants) as code. State is kept in S3. |
| CI/CD | **GitHub Actions** | CI lints and validates everything on each push; CD builds and publishes the image. |
| Secrets | **AWS SSM Parameter Store** | Encrypted, access-controlled, and read at run time, so secrets never reach code or images. |
| Python tooling | **uv**, **ruff** | Fast dependency management and linting. |

## Orchestration (Airflow)

| DAG | Schedule | Flow |
|---|---|---|
| `cdebite_daily` | 00:00 UTC, covering the previous day | 6 Supabase loads + 2 S3 stream loads in parallel → dbt build staging → intermediate → marts. The source-freshness check runs beside the builds. |
| `cdebite_gsheets_refresh` | Weekly, or manually after a sheet changes | 4 sheet snapshots |
| `cdebite_full_backfill` | Manual only | Full reload of all 12 entities → `dbt build --full-refresh` |

How the pipeline meets the brief's requirements:
- **Idempotent.** A rerun reuses the lake files it already wrote, and the
  loader skips any file version RAW already holds. Each DAG allows one run at
  a time.
- **Incremental.** Supabase loads by time window, S3 copies only changed
  partitions, and the event staging models in dbt are incremental.
- **Retries.** Each task retries 3 times with growing gaps (2 to 20 minutes)
  and has a time limit.
- **Failure alerts.** An email is sent through SMTP once a task's last retry
  has failed.

## CI/CD

| Workflow | Trigger | What it does |
|---|---|---|
| **CI** ([ci.yml](.github/workflows/ci.yml)) | Every pull request, and every push to `main` | `ruff` lint · `terraform fmt` and `validate` on all three stacks · `dbt deps` and `parse` · Docker build, then a check that every DAG imports with retries and alerts |
| **CD** ([cd.yml](.github/workflows/cd.yml)) | After CI passes on `main`, or manually | Builds the image and pushes it to Docker Hub as `<DOCKERHUB_USERNAME>/cdebite-pipeline`, tagged `latest` and `sha-<commit>` |

CI needs no secrets. CD needs two repository secrets: `DOCKERHUB_USERNAME`
and `DOCKERHUB_TOKEN` (a Docker Hub access token with read and write access).

## Setup

### Prerequisites
- **Accounts and tools:** an AWS account and a Snowflake account,
  Docker with Docker Compose, Terraform 1.11 or later, and Python 3.14 with
  [uv](https://docs.astral.sh/uv/) for local development.
- **AWS credentials:** a profile in `~/.aws` with access to S3 and SSM.
- **These SSM parameters**, created by hand so no secret is ever in code:

  | Parameter | Contents |
  |---|---|
  | `/production/supabase/database/credentials` | Supabase Postgres connection |
  | `/production/cdebite/ha-snowflake/private-key` | Snowflake private key (encrypted PEM) |
  | `/production/cdebite/ha-snowflake/private-key-passphrase` | Its passphrase |
  | `/production/cdebite/ha-snowflake/public-key` | Matching public key, registered on the service user |
  | `/production/cdebite/ha-ggl-drv/service-account-json` | Google service account with read access to the trackers |

### 1. Infrastructure (Terraform)
```bash
cd cdebite-discovery/terraform/bootstrap                && terraform init && terraform apply
cd ../environments/dev/raw-storage                      && terraform init && terraform apply
cd ../snowflake                                         && terraform init && terraform plan -out tfplan && terraform apply tfplan
```
The stacks are applied in this order: the state bucket, then the raw lake,
then Snowflake. See the [Terraform README](cdebite-discovery/terraform/README.md).

### 2. Run Airflow locally
```bash
cd cdebite-discovery
cp .env.example .env          # set FERNET_KEY, AIRFLOW__API_AUTH__JWT_SECRET, admin login,
                              # AWS_PROFILE, alert email and SMTP (commands are in the file)
docker compose build          # Airflow 3.3.2 + code + DAGs + dbt
docker compose up airflow-init
docker compose up -d
```
Open http://localhost:8080 and unpause the DAGs.
- **First time:** run `cdebite_full_backfill` once to load all history.
- **After that:** `cdebite_daily` and `cdebite_gsheets_refresh` keep the
  data current.

To use the published image instead of building it, set
`AIRFLOW_IMAGE_NAME=<dockerhub-user>/cdebite-pipeline:latest` in `.env` and
skip `docker compose build`.

### 3. Develop locally (optional)
```bash
cd cdebite-discovery
uv sync
uvx ruff check .
python -m src.ingestion.pipeline supabase orders             # one full load, outside Airflow
cd dbt/cdebite_analytics && dbt build --profiles-dir .        # needs the variables in profiles.yml
```

## Insights

These come from the October 2026 data (15,500 orders, 12,402 delivered, four
cities).

**1. Each delivered order earns about €9.60, but courier costs hide a larger problem.**

| | EUR |
|---|---:|
| Platform revenue (commission + delivery fees) | 228,025 |
| − Promotion cost | 20,863 |
| − Courier cost (time spent on the order) | 74,257 |
| − Refunds | 13,592 |
| **= Net contribution margin** | **119,313** (≈ €9.62 per order) |

The margin per order is similar in every city (€9.06–€9.99). But couriers are
paid €293,966 for their shifts, about four times the cost of the time they
spend on orders. **1,814 of the 3,472 shifts deliver nothing at all.**

**2. More than half of the deliveries are late, mostly because shifts don't match demand.**
Against a 45-minute target, **57% of deliveries are late** (7,041 of 12,402).
Primary causes:

| Cause | Late orders |
|---|---:|
| Shift coverage gap: no courier on shift when the order came in | 3,769 |
| Restaurant preparation slower than its usual time | 1,608 |
| Courier transit | 899 |
| Order acceptance | 526 |
| No single dominant stage | 177 |
| Peak-hour congestion | 62 |

Shifts start only between 08:00 and 19:00, but orders arrive around the
clock. Only 2,355 of 12,402 delivered orders fall inside a courier's shift.
**Scheduling shifts to match order times is the biggest lever**: it would cut
both delays and the cost of idle shifts.

**3. Promotions bring customers back, but they are not applied as designed.**
- **Repeat orders:** about 61–65% of promo orders are followed by a
  full-price order within 30 days, and the rate is similar for every code.
  So no single promotion clearly beats the others.
- **Discounts:** every code is applied as about 15% capped at €7, whatever the
  promo sheet says. For example, `SAVE20` and `VIP25` are listed as €5 fixed.
  The checkout logic should be checked against the campaign terms.

**4. The app funnel can't be measured from this data yet.**
All 15,500 app sessions in the event stream end in an order. Abandoned
sessions aren't being captured, so drop-off can't be measured. The
tracking should also send events for sessions that don't convert.

**5. Data reliability**
- **Clean core data.** Order amounts are consistent, and every non-cancelled
  order has exactly one successful payment equal to its total. 1,827 orders
  needed a payment retry.
- **Messy sheet data, fixed in staging.**
  - 220 of 662 support tickets used `#`-prefixed, upper-case order IDs. All of
    them match orders after cleaning.
  - The trackers mix date formats, which staging also handles.
- **Tests on every build.** Each `dbt build` runs 165 tests (keys,
  relationships, accepted values, business rules) across 34 models, and all
  pass.
- **Freshness monitoring.** Airflow checks every day that each source has
  been loaded within 48 hours, and emails an alert if not.
