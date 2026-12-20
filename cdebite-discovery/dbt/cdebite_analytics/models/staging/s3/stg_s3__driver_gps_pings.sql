{{
    config(
        materialized='incremental',
        unique_key='ping_id',
        incremental_strategy='merge',
        on_schema_change='append_new_columns'
    )
}}

-- One row per courier GPS ping. Incremental: each run only reads rows loaded
-- into RAW since the last run.
--
-- Duplicates: a ping_id can be sent twice by device retries, or re-delivered
-- with a late partition. The most recently loaded copy wins; within one load,
-- the first copy received wins.

with source as (

    select * from {{ source('s3', 'driver_gps_pings') }}
    {% if is_incremental() %}
    where _loaded_at > (select max(_loaded_at) from {{ this }})
    {% endif %}

),

cleaned as (

    select
        {{ clean_text(field('ping_id')) }}                          as ping_id,
        {{ clean_uuid(field('courier_id')) }}                       as courier_id,
        {{ clean_uuid(field('order_id')) }}                         as order_id,
        {{ variant_ts(field('ping_timestamp')) }}                   as ping_timestamp,
        {{ variant_ts(field('received_at')) }}                      as received_at,
        {{ field('latitude') }}::float                              as latitude,
        {{ field('longitude') }}::float                             as longitude,
        {{ field('speed_kmh') }}::float                             as speed_kmh,
        {{ field('heading_deg') }}::float                           as heading_deg,
        {{ field('accuracy_m') }}::float                            as accuracy_m,
        {{ clean_code(field('courier_status')) }}                   as courier_status,
        {{ field('battery_pct') }}::integer                         as battery_pct,
        _source_file,
        _loaded_at,
        _batch_id,
        _file_row_number

    from source

)

select
    ping_id,
    courier_id,
    order_id,
    ping_timestamp,
    ping_timestamp::date                                            as ping_date,
    received_at,
    datediff('second', ping_timestamp, received_at)                 as receive_lag_seconds,
    latitude,
    longitude,
    speed_kmh,
    heading_deg,
    accuracy_m,
    courier_status,
    battery_pct,
    _source_file,
    _loaded_at,
    _batch_id

from cleaned
qualify row_number() over (
    partition by ping_id
    order by _loaded_at desc, received_at asc, _file_row_number asc
) = 1
