-- One row per promo code, from the latest snapshot of the sheet.
-- Promo codes are upper-cased so they match orders and app events
-- ('save20' and 'SAVE20' are the same code).

with latest_snapshot as (

    select *
    from {{ source('gsheets', 'marketing_campaigns_promos') }}
    qualify _loaded_at = max(_loaded_at) over ()

),

cleaned as (

    select
        upper({{ clean_text(field('campaign_promo_id')) }})         as campaign_promo_id,
        {{ clean_text(field('campaign_name')) }}                    as campaign_name,
        upper({{ clean_text(field('promo_code')) }})                as promo_code,
        {{ clean_code(field('discount_type')) }}                    as discount_type,
        {{ parse_number(field('discount_value')) }}                 as discount_value,
        {{ parse_number(field('min_order_subtotal')) }}             as min_order_subtotal,
        {{ parse_ts(field('start_date')) }}::date                   as start_date,
        {{ parse_ts(field('end_date')) }}::date                     as end_date,
        {{ clean_city(field('target_city')) }}                      as target_city,
        _loaded_at,
        _batch_id,
        _file_row_number

    from latest_snapshot

)

select * exclude (_file_row_number)
from cleaned
qualify row_number() over (partition by promo_code order by _file_row_number) = 1
