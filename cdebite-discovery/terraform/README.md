# CDEBite infrastructure (Terraform)

All the cloud infrastructure behind the CDEBite data platform is defined here:
the S3 buckets in AWS, and the database, compute, access control and raw tables
in Snowflake. Nothing in AWS or Snowflake was created by hand, except the inputs
listed under [Prerequisites](#prerequisites).

## Layout

```
terraform/
├── bootstrap/                    # 1. S3 bucket that holds Terraform state
└── environments/
    └── dev/
        ├── raw-storage/          # 2. S3 raw data lake bucket
        └── snowflake/            # 3. Snowflake warehouse, database, roles, raw tables
```

Each folder is a separate Terraform stack with its own state file. Splitting
them keeps a Snowflake change from ever touching the buckets, and the reverse.
Apply them in the numbered order.

| Stack | State key | Provider(s) | What it manages |
|---|---|---|---|
| `bootstrap` | `bootstrap/terraform.tfstate` | AWS `~> 6.0` | Terraform state bucket |
| `environments/dev/raw-storage` | `dev/raw-storage/terraform.tfstate` | AWS `~> 6.0` | Raw lake bucket |
| `environments/dev/snowflake` | `dev/snowflake/terraform.tfstate` | AWS `~> 6.0`, Snowflake `~> 2.25` | Everything in Snowflake |

Region: `eu-central-1`. All AWS resources carry the default tags
`Project=CDEBite`, `Environment=dev` and `ManagedBy=Terraform`.

## Remote state

State is stored in S3, not on a laptop, as the brief requires:

- **Bucket:** `cdebite-tfstate-aa3e39f0-eu-central-1`, one key per stack.
- **Encryption:** `encrypt = true` on the backend, plus AES-256 on the bucket.
- **Locking:** `use_lockfile = true`, which uses S3's native lock files, so no
  DynamoDB table is needed. This needs Terraform 1.10 or later.
- **History:** versioning is on, so an earlier state can be restored.

The state bucket can't hold its own state before it exists. A fresh setup
therefore applies `bootstrap` with local state first (comment out its
`backend "s3"` block), then moves the state into the bucket with
`terraform init -migrate-state`.

## 1. `bootstrap`: Terraform state bucket

| Resource | Setting |
|---|---|
| `aws_s3_bucket.terraform_state` | `cdebite-tfstate-aa3e39f0-eu-central-1`, `prevent_destroy = true` |
| `aws_s3_bucket_versioning` | Enabled |
| `aws_s3_bucket_server_side_encryption_configuration` | SSE-S3 (AES256) |
| `aws_s3_bucket_public_access_block` | All four public-access blocks on |
| `aws_s3_bucket_ownership_controls` | `BucketOwnerEnforced` (ACLs disabled) |

`prevent_destroy` stops a `terraform destroy` from deleting the state of every
other stack.

## 2. `raw-storage`: S3 raw data lake

The ingestion code writes every extract here as Parquet, with load metadata,
before anything is loaded into Snowflake.

| Resource | Setting |
|---|---|
| `aws_s3_bucket.raw` | `cdebite-raw-ha244341-eu-central-1` (extra tag `DataLayer=raw`) |
| `aws_s3_bucket_versioning` | Enabled, so an overwritten extract can be recovered |
| Encryption, public-access block, ownership controls | Same as the state bucket |

Folder layout written by the ingestion code:

```
supabase/<table>/window=<start>__<end>/part-NNNNN.parquet   # incremental window
supabase/<table>/full/batch=<id>/part-NNNNN.parquet         # full reload
s3/<entity>/year=YYYY/month=MM/day=DD/part-000.parquet       # app_events, driver_gps_pings
gsheets/<entity>/batch=<id>/<entity>.parquet                 # sheet snapshot
```

Outputs: `raw_bucket_name`, `raw_bucket_arn`.

## 3. `snowflake`: warehouse, database, access and raw tables

### Provider and authentication

- **Account:** organization `EIURJTF`, account `MP05231`. Terraform signs in as
  the account's admin user with role `ACCOUNTADMIN`.
- **Login method:** key-pair (`SNOWFLAKE_JWT`). Neither a password nor a key is
  written in the code. The private key and its passphrase are read from AWS SSM
  Parameter Store as **ephemeral** values, so they are never saved in the state
  file. The values come from `data.tf`.
- **Feature flags:** two provider features are switched on:
  - `experimental_features_enabled = ["WRITE_ONLY_ATTRIBUTES"]`, for the
    service user's write-only public key.
  - `preview_features_enabled = ["snowflake_table_resource"]`, because
    `snowflake_table` is still a preview resource in provider 2.25.

| SSM parameter | Used for |
|---|---|
| `/production/cdebite/ha-snowflake/private-key` | Provider login (SecureString) |
| `/production/cdebite/ha-snowflake/private-key-passphrase` | Provider login (SecureString) |
| `/production/cdebite/ha-snowflake/public-key` | Registered on the service user |

### Objects created

| File | Object | Details |
|---|---|---|
| `warehouse.tf` | `CDEBITE_INGESTION_WH` | Standard, XSMALL, single cluster, auto-suspend after 60 s, auto-resume, created suspended. Shared by ingestion and dbt. |
| `database.tf` | `CDEBITE_DB` | Database for the whole platform |
| `database.tf` | Schemas `RAW`, `STAGING`, `INTERMEDIATE`, `MARTS` | One per layer. dbt's `generate_schema_name` macro maps its layers to these names 1:1. |
| `raw_stage.tf` | `RAW.PARQUET_FORMAT` | Parquet file format with `USE_LOGICAL_TYPE = TRUE`, so timestamps and decimals keep their types |
| `raw_stage.tf` | `RAW.RAW_STAGE` | Internal stage the ingestion job uploads files to (see the next section) |
| `raw_tables.tf` | 12 RAW tables | One per source entity (see [RAW tables](#raw-tables)) |
| `main.tf` | `CDEBITE_INGESTION_ROLE`, `CDEBITE_TRANSFORM_ROLE` | Separate roles for loading data and for dbt |
| `main.tf` | `CDEBITE_INGESTION_SVC` | Service user that the ingestion code, Airflow and dbt sign in as |

### Why an internal stage, not an external S3 stage

The usual way to load S3 into Snowflake is a storage integration: an IAM role
that Snowflake assumes, used by an external stage. **This AWS account doesn't
allow us to create IAM roles**: `iam:CreateRole` is denied for our user group.
So the design is:

1. The Python ingestion job already has S3 access. It downloads each Parquet
   file from the raw bucket.
2. It uploads the file to `RAW.RAW_STAGE` with `PUT`.
3. It loads the file into the RAW table with `COPY INTO`, then removes it from
   the stage.

No AWS credentials are stored in Snowflake. A storage integration, an IAM role
and an external stage were written first, then removed.

### RAW tables

`raw_tables.tf` creates 12 tables with `for_each` over a single map. Each is
named `<SOURCE>__<ENTITY>`:

| Source | Tables |
|---|---|
| Supabase Postgres | `SUPABASE__USERS`, `SUPABASE__RESTAURANTS`, `SUPABASE__ORDERS`, `SUPABASE__ORDER_ITEMS`, `SUPABASE__PAYMENTS`, `SUPABASE__COURIERS` |
| S3 event lake | `S3__APP_EVENTS`, `S3__DRIVER_GPS_PINGS` |
| Google Drive sheets | `GSHEETS__COURIER_SHIFTS_INCENTIVES`, `GSHEETS__MARKETING_CAMPAIGNS_PROMOS`, `GSHEETS__RESTAURANT_COMMISSION_CONTRACTS`, `GSHEETS__SUPPORT_REFUNDS_DISPUTES` |

Every table has the same five columns:

| Column | Type | Meaning |
|---|---|---|
| `RECORD` | `VARIANT` | The whole source row |
| `_SOURCE_FILE` | `VARCHAR` | Staged file the row came from (`METADATA$FILENAME`) |
| `_FILE_ROW_NUMBER` | `NUMBER(38,0)` | Row number within that file |
| `_LOADED_AT` | `TIMESTAMP_TZ(9)` | When the row was loaded |
| `_BATCH_ID` | `VARCHAR` | Airflow run that loaded it |

**Why a single VARIANT column:** a new, renamed or retyped source column never
breaks a load, and RAW keeps exactly what arrived. dbt staging extracts, casts
and cleans each field. Terraform owns the tables, so the ingestion role never
needs `CREATE TABLE`.

### Access control

Least privilege. Each role gets only what its job needs.

| Role | Privileges |
|---|---|
| `CDEBITE_INGESTION_ROLE` | `USAGE` on the warehouse, the database and the `RAW` schema; `READ` and `WRITE` on `RAW_STAGE` (PUT, COPY, REMOVE); `USAGE` on `PARQUET_FORMAT`; `INSERT` and `SELECT` on each of the 12 RAW tables. Nothing outside RAW. |
| `CDEBITE_TRANSFORM_ROLE` (dbt) | `USAGE` on the warehouse and the database. **RAW is read-only:** `USAGE` on the schema, plus `SELECT` on all current and future tables. `USAGE`, `CREATE TABLE` and `CREATE VIEW` on `STAGING`, `INTERMEDIATE` and `MARTS`. |

- **Role hierarchy:** both roles are granted to `SYSADMIN`. This is Snowflake's
  recommended setup: SYSADMIN can manage the objects they own, and both roles
  appear in Snowsight's role views.
- **Which role writes where:** only ingestion can write RAW, and only dbt can
  write the downstream schemas.

### Service user `CDEBITE_INGESTION_SVC`

| Setting | Value | Why |
|---|---|---|
| Type | `SERVICE` | Cannot sign in with a password or through the web UI |
| Authentication | RSA key pair | The public key comes from SSM through the write-only `rsa_public_key_wo` attribute, so it isn't kept in state |
| Roles | Both CDEBite roles; default role is ingestion | dbt switches to the transform role in `profiles.yml` |
| Default secondary roles | `NONE` | Each session runs with exactly one role's privileges |
| Default warehouse / namespace | `CDEBITE_INGESTION_WH` / `CDEBITE_DB.RAW` | |
| `TIMEZONE` | `UTC` | The account default is `America/Los_Angeles`. With UTC, `_LOADED_AT` and every derived timestamp are in UTC. |

**Rotating the key:** put the new public key in SSM, then increase
`rsa_public_key_wo_version` by one. Terraform only re-sends a write-only value
when its version number changes.

Outputs: `ingestion_warehouse_name`, `cdebite_database_name`,
`cdebite_schemas`, `raw_stage_name`.

## Prerequisites

- **Terraform 1.11 or later.** Ephemeral resources and write-only attributes
  need it.
- **AWS credentials** for account `eu-central-1` with S3 and SSM access. Use a
  local profile; credentials are never committed.
- **The three SSM parameters above.** They were created by hand, outside
  Terraform, so that no key ever appears in code or state.
- **The public key on the Snowflake admin user** that Terraform signs in as.
  It was registered once by hand, because Terraform needs it before it can
  manage anything.

## Running

```bash
cd terraform/bootstrap                 && terraform init && terraform plan
cd ../environments/dev/raw-storage     && terraform init && terraform plan
cd ../snowflake                        && terraform init && terraform plan -out tfplan
terraform apply tfplan
```

Review every plan before you apply it. All the Snowflake changes in this
project were applied from a saved plan file, as above.

## Issues met along the way

| Symptom | Cause | Fix |
|---|---|---|
| Editor marks `rsa_public_key_wo` as "Unexpected attribute" | The Terraform language server had an old schema. `terraform validate` passed. | Restart the Terraform language server |
| `Error acquiring the state lock` (S3 `412 PreconditionFailed`) | A plan was interrupted and left its lock file behind | `terraform force-unlock <LOCK_ID>`, only after making sure no other run is active |
| `iam:CreateRole` AccessDenied | Our AWS user group can't create IAM roles | Switched from storage integration + external stage to an internal stage (see above) |
| `snowflake_table` refused as a preview resource | Provider 2.x makes preview resources opt-in | Added `snowflake_table_resource` to `preview_features_enabled` in the **provider** block, not in the resource |
| Roles and service user missing from the Snowsight UI | Custom roles weren't granted to any system role | Granted both roles to `SYSADMIN` |
| Session timestamps (`CURRENT_TIMESTAMP()`, `_LOADED_AT`) in Pacific time | The account default time zone is `America/Los_Angeles` | Set `timezone = "UTC"` on the service user |

## Secrets

- No key, password or passphrase is in these files or in the state.
- Snowflake keys are read from SSM as ephemeral values.
- The service user's public key is a write-only attribute.
- `.gitignore` excludes `.terraform/`, state files, plan files and
  `terraform.tfvars`. Keep any other `*.tfvars` file that holds a secret out
  of Git too.
