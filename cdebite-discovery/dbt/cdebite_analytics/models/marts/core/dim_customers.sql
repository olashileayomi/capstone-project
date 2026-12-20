-- One row per customer (user), with profile attributes and lifetime order
-- behaviour. customer_segment groups customers by how often they order.

with users as (

    select * from {{ ref('stg_supabase__users') }}

),

orders as (

    select * from {{ ref('int_orders__enriched') }}

),

order_stats as (

    select
        user_id,
        min(placed_at)                                                     as first_order_at,
        max(placed_at)                                                     as last_order_at,
        count(*)                                                           as total_orders,
        count_if(is_delivered)                                             as delivered_orders,
        count_if(is_cancelled)                                             as cancelled_orders,
        count_if(has_promo)                                                as promo_orders,
        sum(iff(is_delivered, subtotal_amount, 0))                         as lifetime_food_spend,
        sum(net_contribution_margin)                                       as lifetime_net_contribution_margin,
        max(iff(is_first_order, promo_code, null))                         as acquisition_promo_code

    from orders
    group by user_id

)

select
    users.user_id,
    users.full_name,
    users.email,
    users.is_valid_email,
    users.phone_number,
    users.city,
    users.account_status,
    users.signup_at,
    order_stats.first_order_at,
    order_stats.last_order_at,
    coalesce(order_stats.total_orders, 0)                                  as total_orders,
    coalesce(order_stats.delivered_orders, 0)                              as delivered_orders,
    coalesce(order_stats.cancelled_orders, 0)                              as cancelled_orders,
    coalesce(order_stats.promo_orders, 0)                                  as promo_orders,
    coalesce(order_stats.lifetime_food_spend, 0)                           as lifetime_food_spend,
    coalesce(order_stats.lifetime_net_contribution_margin, 0)              as lifetime_net_contribution_margin,
    order_stats.acquisition_promo_code,
    case
        when coalesce(order_stats.total_orders, 0) = 0 then 'never_ordered'
        when order_stats.total_orders = 1 then 'one_time'
        when order_stats.total_orders <= 5 then 'occasional'
        when order_stats.total_orders <= 10 then 'regular'
        else 'loyal'
    end                                                                    as customer_segment

from users
left join order_stats using (user_id)
