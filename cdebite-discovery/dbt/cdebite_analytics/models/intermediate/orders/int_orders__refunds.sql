-- One row per order that has a support ticket: refunds and complaint reasons.
-- Only approved refunds are a cost today; pending ones are kept separately
-- because they may still become a cost.

with tickets as (

    select * from {{ ref('stg_gsheets__support_refunds_disputes') }}

)

select
    order_id,
    count(*)                                                            as support_tickets,
    sum(iff(status = 'approved', refund_amount, 0))                     as refund_approved_amount,
    sum(iff(status = 'pending', refund_amount, 0))                      as refund_pending_amount,
    listagg(distinct reason, ', ') within group (order by reason)       as complaint_reasons,
    count_if(reason = 'late_delivery') > 0                              as has_late_delivery_complaint,
    min(created_at)                                                     as first_ticket_at

from tickets
group by order_id
