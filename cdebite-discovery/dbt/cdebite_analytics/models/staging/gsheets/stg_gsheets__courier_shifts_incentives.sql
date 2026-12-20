-- One row per courier shift, from the latest snapshot of the sheet.
-- Every cell arrives as text, so values are parsed defensively: anything
-- that does not parse becomes null and is caught by tests.

with latest_snapshot as (

    select *
    from {{ source('gsheets', 'courier_shifts_incentives') }}
    qualify _loaded_at = max(_loaded_at) over ()

),

cleaned as (

    select
        upper({{ clean_text(field('shift_id')) }})                  as shift_id,
        {{ clean_uuid(field('courier_id')) }}                       as courier_id,
        {{ clean_city(field('city')) }}                             as city,
        {{ clean_code(field('vehicle_type')) }}                     as vehicle_type,
        {{ parse_ts(field('shift_start_ts')) }}                     as shift_start_at,
        {{ parse_ts(field('shift_end_ts')) }}                       as shift_end_at,
        {{ parse_number(field('base_hourly_rate')) }}               as base_hourly_rate,
        {{ parse_number(field('peak_bonus_per_order')) }}           as peak_bonus_per_order,
        _loaded_at,
        _batch_id,
        _file_row_number

    from latest_snapshot

)

select
    shift_id,
    courier_id,
    city,
    vehicle_type,
    shift_start_at,
    shift_end_at,
    -- overnight shifts end the next day, so this stays positive
    datediff('minute', shift_start_at, shift_end_at) / 60.0         as shift_hours,
    base_hourly_rate,
    peak_bonus_per_order,
    _loaded_at,
    _batch_id

from cleaned
qualify row_number() over (partition by shift_id order by _file_row_number) = 1
