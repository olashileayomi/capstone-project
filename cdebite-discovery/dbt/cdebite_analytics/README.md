# cdebite_analytics

dbt project that turns CDEBite's raw data in Snowflake into a tested,
analytics-ready star schema. Runs on the dbt Fusion engine.

It answers the four questions in the CDEBite brief:

| Question | Where to look |
|---|---|
| What is the net contribution margin per order? | `fct_orders.net_contribution_margin` |
| Why are deliveries late or cancelled? | `fct_orders.primary_delay_reason`, `cancellation_stage`, `fct_courier_shifts` |
| Which promos bring customers back, and where do users drop off? | `fct_orders.has_full_price_repeat_in_window`, `fct_app_sessions` |
| Where do the sources disagree? | `is_discount_as_expected`, `is_promo_eligible_use`, `order_id_raw`, the warn-level tests |

## Layers

| Layer | Schema | Materialization | Purpose |
|---|---|---|---|
| Raw | `RAW` | tables (Terraform) | Exact copy of each source row: one `RECORD` VARIANT plus `_SOURCE_FILE`, `_FILE_ROW_NUMBER`, `_LOADED_AT`, `_BATCH_ID`. Written only by ingestion. |
| Staging | `STAGING` | views (S3 models incremental) | One model per source table: fields extracted from `RECORD`, typed, cleaned and deduplicated. |
| Intermediate | `INTERMEDIATE` | views (3 tables) | Joins, enrichment and business rules: margin inputs, delivery timings, courier cost, sessions. |
| Marts | `MARTS` | tables | Star schema of facts and dimensions for analytics, BI and ML. |

Schemas map 1:1 to the ones Terraform creates (see
`macros/generate_schema_name.sql`); dbt never creates schemas.

```
RAW ─► staging (clean) ─► intermediate (join + business rules) ─► marts (facts + dims)
```

## Staging: cleaning

One model per source table, named `stg_<source>__<table>`. The shared macros
in `macros/staging_helpers.sql` apply the same rules everywhere:

| Problem in the sources | Fix | Macro |
|---|---|---|
| IDs typed as `#C2C37A5D-...`, upper case or with spaces | lower-cased, non-UUID characters removed, so they join across sources (220 of 662 support tickets) | `clean_uuid` |
| Stray whitespace, empty strings | trimmed, empty becomes null | `clean_text` |
| Status and category casing | lower-cased | `clean_code` |
| City casing (`lisbon `) | `Lisbon`; `ALL` kept for promos | `clean_city` |
| Promo codes in mixed case (`save20`) | upper-cased everywhere | |
| Emails with spaces or upper case | trimmed, lower-cased, inner spaces removed; `is_valid_email` flag | |
| Mixed date formats in the sheets | ISO first, then day-first formats | `parse_ts` |
| Numbers stored as text with symbols | symbols stripped, then cast | `parse_number` |
| Timestamps in local or mixed time zones | converted to UTC | `variant_ts` |
| `event_properties` as a JSON string | parsed; invalid JSON becomes null | |
| Duplicate retries (events, GPS pings) and re-delivered partitions | one row per ID: latest load wins, then the first copy received | |
| Supabase rows extracted more than once | latest version by `updated_at` | |
| Sheets reloaded every run | latest snapshot only | |

`stg_s3__app_events` and `stg_s3__driver_gps_pings` are incremental (merge
on the event or ping ID) and only read rows loaded since the last run.

## Intermediate: business rules

| Model | Grain | Adds |
|---|---|---|
| `orders/int_orders__payments` | order | attempts, failed retries, amount paid, payment method |
| `orders/int_orders__commission` | order | the commission contract in force **on the order date** and the commission earned |
| `orders/int_orders__refunds` | order with a ticket | approved and pending refunds, complaint reasons |
| `orders/int_orders__promotions` | promo order | campaign, eligibility (dates, city, minimum basket), discount vs campaign rule |
| `orders/int_orders__customer_history` | order | order number, first vs repeat, came back within the window (at full price or not) |
| `orders/int_orders__delivery_timings` | order | minutes per stage, overruns, `is_late`, `primary_delay_reason`, cancellation stage |
| `orders/int_orders__enriched` | order | all of the above joined, plus revenue and net contribution margin |
| `couriers/int_orders__courier_shift` | order | shift the order was picked up in, local hour, peak flag |
| `couriers/int_courier_shifts__utilisation` | shift | deliveries, base and peak-bonus pay, orders per hour |
| `couriers/int_orders__courier_cost` | delivered order | courier time on the order × hourly rate + peak bonus |
| `couriers/int_orders__gps_route` | order | ping count, route distance, speed, GPS accuracy, battery |
| `app/int_app_sessions` | session | funnel steps reached, furthest step, drop-off point |

### Net contribution margin (per order, EUR)

```
  commission      subtotal × commission_pct of the contract in force that day
+ delivery fee
− promo discount  the discount actually applied (assumed funded by the platform)
− courier cost    minutes from pickup to delivery × courier hourly rate + peak bonus
− refunds         approved refunds only (pending kept in refund_pending_amount)
```

Revenue counts only for delivered orders; refunds count for every order.
`is_margin_final` marks orders that are delivered or cancelled.

**Courier cost** charges each order for the courier's time on it. The hourly
rate comes from the shift the order was picked up in, or the courier's
average rate when no shift covers the order (`courier_cost_method`). Paid
shift hours with nothing to deliver are a capacity cost, reported per shift in
`fct_courier_shifts`, not spread over orders.

### Primary delay reason (late orders)

Each stage is compared with a benchmark: preparation with the restaurant's
`avg_prep_time_mins`; acceptance and transit with the city median. The stage
with the largest overrun is the reason:

| Reason | Meaning |
|---|---|
| `restaurant_preparation` | cooking and handover took longest over benchmark |
| `order_acceptance` | the restaurant was slow to accept |
| `courier_transit` | the road leg took longest over benchmark, on shift |
| `shift_coverage_gap` | the road leg took longest and no courier shift covered the order |
| `peak_hour_congestion` | no stage over benchmark, during peak hours |
| `no_single_stage` | no stage over benchmark, off peak |

### Business-rule settings

Set in `dbt_project.yml` under `vars:`, so they can change without touching SQL.

> **These are assumptions, not CDEBite requirements.** The brief does not
> define a time zone, delivery target, peak hours or repeat window, so the
> values below were chosen to make the models usable. CDEBite should confirm
> or replace them; every model picks up the change on the next run.

| Var | Assumed value | Used for | Why this value |
|---|---|---|---|
| `local_timezone` | `Europe/Lisbon` | local hour, weekday, peak hours | CDEBite operates in Lisbon, Porto, Braga and Coimbra. Stored timestamps stay UTC; only the `*_local` columns and peak flags use this. |
| `late_delivery_minutes` | `45` | `is_late`, `primary_delay_reason` | A common food-delivery promise. At 45 minutes 57% of October deliveries count as late, so the threshold strongly affects the late-delivery figures. |
| `peak_hours_local` | `[12, 13, 14, 19, 20, 21]` | `is_peak_hour`, courier peak bonus | Typical lunch and dinner peaks. The shift sheet pays a "peak bonus per order" but does not say which hours are peak. |
| `repeat_order_window_days` | `30` | `has_repeat_order_in_window`, `has_full_price_repeat_in_window` | A standard retention window for judging whether a promo brought a customer back. |

Other assumptions built into the models:

- **Promo discounts are funded by the platform**, so they reduce the
  platform's margin rather than the restaurant's payout.
- **Courier pay is hourly**, so an order is charged for the courier's time
  on it (pickup to delivery); idle shift hours are a capacity cost.
- **Shift sheet times are UTC**, like every other source. Shifting them by
  -2 to +2 hours did not improve how many orders fall inside a shift.
- **Only approved refunds are a cost**; pending refunds are reported
  separately.

## Marts: star schema

All in `models/marts/core/`, built as tables.

| Model | Grain | Use it for |
|---|---|---|
| `fct_orders` | order | profitability, delivery performance, promotions, customer behaviour |
| `fct_payments` | payment attempt | payment failures and retries by method |
| `fct_courier_shifts` | courier shift | shift coverage, idle shifts, courier pay |
| `fct_app_sessions` | app session | ordering funnel |
| `fct_support_tickets` | support ticket | complaints and refunds against delivery performance |
| `dim_customers` | customer | profile, lifetime stats, `customer_segment`, acquisition promo |
| `dim_restaurants` | restaurant | cuisine, city, current commission |
| `dim_couriers` | courier | vehicle, city, shift totals, pay rates |
| `dim_promotions` | promo code | campaign rules from the marketing sheet |
| `dim_date` | day (2025-2027) | calendar attributes; join on `*_date_key` |

```
                 dim_customers   dim_restaurants   dim_couriers
                         \             |             /
        dim_promotions ── fct_orders ─────────────── dim_date
                         /      |       \
           fct_payments  fct_support_tickets  fct_app_sessions
                                              fct_courier_shifts ── dim_couriers
```

Keys are the source IDs (cleaned UUIDs); dates join through
`dim_date.date_key` (`YYYYMMDD`). Money is EUR; timestamps are UTC unless the
column ends in `_local`.

## Tests

Every model has its own YAML file next to its SQL (`<model>.yml`).

- **Errors** (fail the build): primary keys `unique` and `not_null`; facts
  join to their dimensions; impossible values such as negative durations.
- **Warnings** (reported, do not fail): data-quality findings expected in
  the sources, such as orphan IDs, invalid emails, promo misuse and discounts
  that differ from the campaign sheet. Their failure counts are the
  data-quality report.

## Findings from the October 2026 data

- **Margin:** €119k net contribution on 12,402 delivered orders, about €9.60
  per order, similar across the four cities.
- **Shift coverage:** couriers are paid for about 4× the time spent on
  orders. 1,814 of 3,472 shifts deliver nothing, while shifts start only
  between 08:00 and 19:00 and orders arrive around the clock.
- **Delays:** with a 45-minute target, 57% of deliveries are late; the
  leading cause is the shift coverage gap (3,769 orders), then restaurant
  preparation (1,608).
- **Promotions:** every code is applied as about 15% capped at €7, whatever
  the sheet says (`SAVE20` and `VIP25` are listed as €5 fixed). Roughly 64%
  of promo orders lead to a full-price order within 30 days, similar across
  codes.
- **Funnel:** every session in the event stream ends in an order, so
  abandoned sessions are not captured and drop-off cannot be measured from
  this data.

## Running locally

From this folder, with the connection environment variables set (see
`profiles.yml`):

```bash
export SNOWFLAKE_PRIVATE_KEY_PATH=.. # path to private key in the local
export DBT_PRIVATE_KEY_PASSPHRASE=...   # never commit this

dbt deps --profiles-dir .
dbt debug --profiles-dir .
dbt build --profiles-dir .                       # everything, with tests
dbt build --select marts --profiles-dir .        # one layer
dbt build --full-refresh --select stg_s3__app_events stg_s3__driver_gps_pings --profiles-dir .
dbt source freshness --profiles-dir .
```
