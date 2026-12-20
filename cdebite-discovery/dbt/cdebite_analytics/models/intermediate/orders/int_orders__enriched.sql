{{ config(materialized='table') }}

-- One row per order, with everything needed for profitability, delivery and
-- marketing analysis joined in. The marts build their facts from this model.
--
-- Net contribution margin (platform view), for delivered orders:
--     commission on the food subtotal (contract in force that day)
--   + delivery fee
--   - promo discount            (assumed funded by the platform)
--   - courier cost              (courier's time on the order x hourly rate + peak bonus)
--   - approved refunds
-- Cancelled and in-progress orders earn nothing yet; refunds still count.
-- is_margin_final marks orders whose outcome is settled.

with orders as (

    select * from {{ ref('stg_supabase__orders') }}

),

combined as (

    select
        orders.order_id,
        orders.user_id,
        orders.restaurant_id,
        orders.courier_id,
        orders.order_status,
        orders.order_status = 'delivered'                                   as is_delivered,
        orders.order_status = 'cancelled'                                   as is_cancelled,
        orders.order_status in ('delivered', 'cancelled')                   as is_margin_final,
        orders.placed_at,
        orders.preparing_at,
        orders.picked_up_at,
        orders.delivered_at,
        orders.cancelled_at,
        orders.delivery_latitude,
        orders.delivery_longitude,

        restaurants.restaurant_name,
        restaurants.city,
        restaurants.cuisine_type,
        couriers.vehicle_type                                               as courier_vehicle_type,

        -- amounts on the order
        orders.subtotal_amount,
        orders.delivery_fee,
        orders.discount_amount,
        orders.total_amount,

        -- payments
        payments.payment_attempts,
        payments.failed_payment_attempts,
        payments.has_payment_retry,
        coalesce(payments.is_paid, false)                                   as is_paid,
        payments.amount_paid,
        payments.payment_method,
        payments.paid_at,

        -- commission
        commission.contract_id,
        commission.commission_pct,
        commission.commission_amount,

        -- promotion
        orders.promo_code,
        orders.promo_code is not null                                       as has_promo,
        promotions.campaign_name,
        promotions.discount_type,
        promotions.is_eligible_use                                          as is_promo_eligible_use,
        promotions.is_discount_as_expected,

        -- customer history
        history.customer_order_number,
        history.is_first_order,
        history.days_since_previous_order,
        history.has_repeat_order_in_window,
        history.has_full_price_repeat_in_window,

        -- refunds
        coalesce(refunds.support_tickets, 0)                                as support_tickets,
        coalesce(refunds.refund_approved_amount, 0)                         as refund_approved_amount,
        coalesce(refunds.refund_pending_amount, 0)                          as refund_pending_amount,
        refunds.complaint_reasons,

        -- courier cost
        courier_cost.shift_id,
        courier_cost.courier_cost,
        courier_cost.courier_cost_method,

        -- delivery timings
        timings.placed_at_local,
        timings.placed_hour_local,
        timings.placed_day_local,
        timings.is_peak_hour,
        timings.is_within_courier_shift,
        timings.minutes_to_accept,
        timings.minutes_preparing,
        timings.minutes_in_transit,
        timings.minutes_to_deliver,
        timings.is_late,
        timings.primary_delay_reason,
        timings.cancellation_stage,
        timings.route_distance_km

    from orders
    left join {{ ref('stg_supabase__restaurants') }}     as restaurants  on restaurants.restaurant_id = orders.restaurant_id
    left join {{ ref('stg_supabase__couriers') }}        as couriers     on couriers.courier_id = orders.courier_id
    left join {{ ref('int_orders__payments') }}          as payments     on payments.order_id = orders.order_id
    left join {{ ref('int_orders__commission') }}        as commission   on commission.order_id = orders.order_id
    left join {{ ref('int_orders__promotions') }}        as promotions   on promotions.order_id = orders.order_id
    left join {{ ref('int_orders__customer_history') }}  as history      on history.order_id = orders.order_id
    left join {{ ref('int_orders__refunds') }}           as refunds      on refunds.order_id = orders.order_id
    left join {{ ref('int_orders__courier_cost') }}      as courier_cost on courier_cost.order_id = orders.order_id
    left join {{ ref('int_orders__delivery_timings') }}  as timings      on timings.order_id = orders.order_id

)

select
    *,
    iff(is_delivered, coalesce(commission_amount, 0) + delivery_fee, 0)    as platform_revenue,
    iff(is_delivered, discount_amount, 0)                                   as promo_cost,
    iff(is_delivered, coalesce(courier_cost, 0), 0)                         as courier_cost_incurred,
    refund_approved_amount                                                  as refund_cost,
    platform_revenue - promo_cost - courier_cost_incurred - refund_cost    as net_contribution_margin,
    round(div0null(net_contribution_margin, subtotal_amount) * 100, 2)      as net_contribution_margin_pct

from combined
