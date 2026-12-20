-- One row per courier. Couriers have no updated_at, so the most recently
-- loaded copy wins.

with source as (

    select * from {{ source('supabase', 'couriers') }}

),

cleaned as (

    select
        {{ clean_uuid(field('courier_id')) }}                       as courier_id,
        {{ clean_text(field('full_name')) }}                        as full_name,
        {{ clean_text(field('phone_number')) }}                     as phone_number,
        {{ clean_city(field('city')) }}                             as city,
        {{ clean_code(field('vehicle_type')) }}                     as vehicle_type,
        {{ variant_ts(field('created_at')) }}                       as created_at,
        _loaded_at,
        _batch_id,
        _file_row_number

    from source

)

select * exclude (_file_row_number)
from cleaned
qualify row_number() over (
    partition by courier_id
    order by _loaded_at desc, _file_row_number desc
) = 1
