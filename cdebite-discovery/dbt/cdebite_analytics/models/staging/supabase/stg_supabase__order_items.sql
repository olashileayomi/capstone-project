-- One row per order line item. Items have no updated_at, so the most
-- recently loaded copy wins.

with source as (

    select * from {{ source('supabase', 'order_items') }}

),

cleaned as (

    select
        {{ clean_uuid(field('order_item_id')) }}                    as order_item_id,
        {{ clean_uuid(field('order_id')) }}                         as order_id,
        {{ clean_text(field('item_name')) }}                        as item_name,
        {{ clean_code(field('item_category')) }}                    as item_category,
        {{ field('quantity') }}::integer                            as quantity,
        {{ field('unit_price') }}::number(12, 2)                    as unit_price,
        {{ field('line_total') }}::number(12, 2)                    as line_total,
        {{ variant_ts(field('created_at')) }}                       as created_at,
        _loaded_at,
        _batch_id,
        _file_row_number

    from source

)

select * exclude (_file_row_number)
from cleaned
qualify row_number() over (
    partition by order_item_id
    order by _loaded_at desc, _file_row_number desc
) = 1
