{{
    config(
        materialized='incremental',
        unique_key='event_id',
        incremental_strategy='merge',
        on_schema_change='append_new_columns'
    )
}}

-- One row per app event. Incremental: each run only reads rows loaded into
-- RAW since the last run.
--
-- Duplicates: the same event_id can appear twice when the app retries, or
-- when a late or corrected partition is re-delivered. The most recently
-- loaded copy wins (a re-delivered partition replaces the old one); within
-- one load, the first copy ingested wins.

with source as (

    select * from {{ source('s3', 'app_events') }}
    {% if is_incremental() %}
    where _loaded_at > (select max(_loaded_at) from {{ this }})
    {% endif %}

),

cleaned as (

    select
        {{ clean_text(field('event_id')) }}                         as event_id,
        {{ clean_text(field('session_id')) }}                       as session_id,
        {{ clean_uuid(field('user_id')) }}                          as user_id,
        {{ clean_uuid(field('order_id')) }}                         as order_id,
        {{ clean_uuid(field('restaurant_id')) }}                    as restaurant_id,
        {{ clean_code(field('event_name')) }}                       as event_name,
        {{ variant_ts(field('event_timestamp')) }}                  as event_timestamp,
        {{ variant_ts(field('ingested_at')) }}                      as ingested_at,
        upper({{ clean_text(field('promo_code')) }})                as promo_code,
        {{ clean_code(field('device_platform')) }}                  as device_platform,
        {{ clean_text(field('app_version')) }}                      as app_version,
        {{ clean_city(field('city')) }}                             as city,
        -- stored as a JSON string in the source; null if it is not valid JSON
        try_parse_json({{ field('event_properties') }}::string)     as event_properties,
        _source_file,
        _loaded_at,
        _batch_id,
        _file_row_number

    from source

)

select
    event_id,
    session_id,
    user_id,
    order_id,
    restaurant_id,
    event_name,
    event_timestamp,
    event_timestamp::date                                           as event_date,
    ingested_at,
    -- how late the event reached the platform, for late-arrival analysis
    datediff('second', event_timestamp, ingested_at)                as ingestion_lag_seconds,
    promo_code,
    device_platform,
    app_version,
    city,
    event_properties,
    _source_file,
    _loaded_at,
    _batch_id

from cleaned
qualify row_number() over (
    partition by event_id
    order by _loaded_at desc, ingested_at asc, _file_row_number asc
) = 1
