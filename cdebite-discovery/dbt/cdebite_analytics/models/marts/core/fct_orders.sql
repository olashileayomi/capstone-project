-- One row per order: the central fact for profitability, delivery
-- performance and promotion analysis.
-- Join to dim_customers (user_id), dim_restaurants (restaurant_id),
-- dim_couriers (courier_id), dim_promotions (promo_code) and dim_date
-- (order_date_key). Money is in EUR; timestamps are UTC unless *_local.

select
    -- keys
    order_id,
    user_id,
    restaurant_id,
    courier_id,
    promo_code,
    contract_id,
    shift_id,
    to_number(to_char(placed_at::date, 'YYYYMMDD'))                        as order_date_key,

    -- status
    order_status,
    is_delivered,
    is_cancelled,
    is_margin_final,
    cancellation_stage,

    -- when
    placed_at,
    preparing_at,
    picked_up_at,
    delivered_at,
    cancelled_at,
    placed_at_local,
    placed_hour_local,
    placed_day_local,
    is_peak_hour,

    -- where / what
    city,
    cuisine_type,
    courier_vehicle_type,

    -- order amounts
    subtotal_amount,
    delivery_fee,
    discount_amount,
    total_amount,

    -- payment
    payment_method,
    payment_attempts,
    failed_payment_attempts,
    has_payment_retry,
    is_paid,
    amount_paid,

    -- profitability
    commission_pct,
    commission_amount,
    platform_revenue,
    promo_cost,
    courier_cost_incurred                                                  as courier_cost,
    courier_cost_method,
    refund_cost,
    refund_pending_amount,
    net_contribution_margin,
    net_contribution_margin_pct,

    -- promotion
    has_promo,
    campaign_name,
    is_promo_eligible_use,
    is_discount_as_expected,

    -- customer behaviour
    customer_order_number,
    is_first_order,
    days_since_previous_order,
    has_repeat_order_in_window,
    has_full_price_repeat_in_window,

    -- delivery performance
    is_within_courier_shift,
    minutes_to_accept,
    minutes_preparing,
    minutes_in_transit,
    minutes_to_deliver,
    route_distance_km,
    is_late,
    primary_delay_reason,

    -- support
    support_tickets,
    complaint_reasons

from {{ ref('int_orders__enriched') }}
