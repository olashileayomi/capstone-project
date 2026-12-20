-- One row per order: where it sits in the customer's order history.
-- Drives "first order vs repeat" and "did a promo bring the customer back".
-- Cancelled orders are included: they are still an attempt to buy.

with orders as (

    select order_id, user_id, placed_at, promo_code, order_status
    from {{ ref('stg_supabase__orders') }}

),

sequenced as (

    select
        order_id,
        user_id,
        row_number() over (partition by user_id order by placed_at, order_id)     as customer_order_number,
        lag(placed_at)  over (partition by user_id order by placed_at, order_id)  as previous_order_at,
        lead(placed_at) over (partition by user_id order by placed_at, order_id)  as next_order_at,
        lead(promo_code) over (partition by user_id order by placed_at, order_id) as next_order_promo_code,
        placed_at

    from orders

)

select
    order_id,
    user_id,
    customer_order_number,
    customer_order_number = 1                                               as is_first_order,
    previous_order_at,
    datediff('day', previous_order_at, placed_at)                           as days_since_previous_order,
    next_order_at,
    coalesce(
        next_order_at <= dateadd('day', {{ var('repeat_order_window_days') }}, placed_at),
        false)                                                              as has_repeat_order_in_window,
    -- came back and paid full price: the promo created a habit, not just a discount
    coalesce(
        next_order_at <= dateadd('day', {{ var('repeat_order_window_days') }}, placed_at)
        and next_order_promo_code is null,
        false)                                                              as has_full_price_repeat_in_window

from sequenced
