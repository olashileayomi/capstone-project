-- One row per order: the latest version by updated_at across all loads.
-- Status timestamps are kept as-is; lifecycle checks happen in tests and marts.

with source as (

    select * from {{ source('supabase', 'orders') }}

),

cleaned as (

    select
        {{ clean_uuid(field('order_id')) }}                         as order_id,
        {{ clean_uuid(field('user_id')) }}                          as user_id,
        {{ clean_uuid(field('restaurant_id')) }}                    as restaurant_id,
        {{ clean_uuid(field('courier_id')) }}                       as courier_id,
        upper({{ clean_text(field('promo_code')) }})                as promo_code,
        {{ clean_code(field('order_status')) }}                     as order_status,
        {{ field('subtotal_amount') }}::number(12, 2)               as subtotal_amount,
        {{ field('delivery_fee') }}::number(12, 2)                  as delivery_fee,
        {{ field('discount_amount') }}::number(12, 2)               as discount_amount,
        {{ field('total_amount') }}::number(12, 2)                  as total_amount,
        {{ field('delivery_latitude') }}::number(9, 6)              as delivery_latitude,
        {{ field('delivery_longitude') }}::number(9, 6)             as delivery_longitude,
        {{ variant_ts(field('placed_at')) }}                        as placed_at,
        {{ variant_ts(field('preparing_at')) }}                     as preparing_at,
        {{ variant_ts(field('picked_up_at')) }}                     as picked_up_at,
        {{ variant_ts(field('delivered_at')) }}                     as delivered_at,
        {{ variant_ts(field('cancelled_at')) }}                     as cancelled_at,
        {{ variant_ts(field('updated_at')) }}                       as updated_at,
        _loaded_at,
        _batch_id,
        _file_row_number

    from source

)

select * exclude (_file_row_number)
from cleaned
qualify row_number() over (
    partition by order_id
    order by updated_at desc, _loaded_at desc, _file_row_number desc
) = 1
