-- One row per support ticket (refund or dispute).
-- Linked to the order so complaints can be read next to delivery
-- performance, e.g. late_delivery tickets against is_late.

with tickets as (

    select * from {{ ref('stg_gsheets__support_refunds_disputes') }}

),

orders as (

    select order_id, user_id, restaurant_id, courier_id, is_late, primary_delay_reason
    from {{ ref('int_orders__enriched') }}

)

select
    tickets.ticket_id,
    tickets.order_id,
    tickets.order_id_raw,
    orders.user_id,
    orders.restaurant_id,
    orders.courier_id,
    to_number(to_char(tickets.created_at::date, 'YYYYMMDD'))               as ticket_date_key,
    tickets.created_at,
    tickets.reason,
    tickets.status,
    tickets.status = 'approved'                                            as is_approved,
    tickets.refund_amount,
    iff(tickets.status = 'approved', tickets.refund_amount, 0)             as refund_approved_amount,
    orders.is_late                                                         as order_was_late,
    orders.primary_delay_reason                                            as order_delay_reason

from tickets
left join orders using (order_id)
