-- One row per order that used a promo code: the campaign it belongs to and
-- whether the order met the campaign's rules.
-- The flags let marketing see misuse (codes used outside their city or dates,
-- or below the minimum basket) and discounts that differ from the campaign.

with orders as (

    select o.order_id, o.promo_code, o.subtotal_amount, o.discount_amount, o.placed_at,
           r.city as restaurant_city
    from {{ ref('stg_supabase__orders') }} as o
    left join {{ ref('stg_supabase__restaurants') }} as r using (restaurant_id)
    where o.promo_code is not null

),

promos as (

    select * from {{ ref('stg_gsheets__marketing_campaigns_promos') }}

),

joined as (

    select
        orders.order_id,
        orders.promo_code,
        promos.campaign_promo_id,
        promos.campaign_name,
        promos.discount_type,
        promos.discount_value,
        orders.discount_amount,
        round(
            case promos.discount_type
                when 'percentage'   then orders.subtotal_amount * promos.discount_value / 100
                when 'fixed_amount' then least(promos.discount_value, orders.subtotal_amount)
            end, 2)                                                         as expected_discount_amount,
        promos.campaign_promo_id is not null                                as is_known_promo,
        orders.placed_at::date between promos.start_date and promos.end_date as is_within_campaign_dates,
        promos.target_city = 'ALL' or promos.target_city = orders.restaurant_city
                                                                            as is_in_target_city,
        orders.subtotal_amount >= promos.min_order_subtotal                 as meets_min_order_subtotal

    from orders
    left join promos using (promo_code)

)

select
    *,
    abs(discount_amount - expected_discount_amount) <= 0.01                as is_discount_as_expected,
    coalesce(is_known_promo and is_within_campaign_dates and is_in_target_city
             and meets_min_order_subtotal, false)                          as is_eligible_use

from joined
