-- One row per restaurant: the latest version by updated_at across all loads.

with source as (

    select * from {{ source('supabase', 'restaurants') }}

),

cleaned as (

    select
        {{ clean_uuid(field('restaurant_id')) }}                    as restaurant_id,
        {{ clean_text(field('restaurant_name')) }}                  as restaurant_name,
        {{ clean_code(field('cuisine_type')) }}                     as cuisine_type,
        {{ clean_city(field('city')) }}                             as city,
        {{ clean_text(field('street_address')) }}                   as street_address,
        {{ field('latitude') }}::number(9, 6)                       as latitude,
        {{ field('longitude') }}::number(9, 6)                      as longitude,
        {{ field('avg_prep_time_mins') }}::integer                  as avg_prep_time_mins,
        {{ field('is_active') }}::boolean                           as is_active,
        {{ variant_ts(field('created_at')) }}                       as created_at,
        {{ variant_ts(field('updated_at')) }}                       as updated_at,
        _loaded_at,
        _batch_id,
        _file_row_number

    from source

)

select * exclude (_file_row_number)
from cleaned
qualify row_number() over (
    partition by restaurant_id
    order by updated_at desc, _loaded_at desc, _file_row_number desc
) = 1
