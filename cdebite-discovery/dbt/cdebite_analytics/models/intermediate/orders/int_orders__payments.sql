-- One row per order: what happened at payment.
-- Retries are separate attempts on the same order; every order that was not
-- cancelled has exactly one successful attempt, equal to total_amount.

with payments as (

    select * from {{ ref('stg_supabase__payments') }}

)

select
    order_id,
    count(*)                                                        as payment_attempts,
    count_if(payment_status = 'failed')                             as failed_payment_attempts,
    count_if(payment_status = 'succeeded')                          as successful_payments,
    -- a retry is a second attempt; a single failed attempt is not a retry
    count(*) > 1                                                    as has_payment_retry,
    count_if(payment_status = 'succeeded') > 0                      as is_paid,
    sum(iff(payment_status = 'succeeded', amount, 0))               as amount_paid,
    max(iff(payment_status = 'succeeded', payment_method, null))    as payment_method,
    -- currency is EUR everywhere today; kept so a second currency is visible
    max(currency)                                                   as currency,
    min(created_at)                                                 as first_payment_attempt_at,
    max(iff(payment_status = 'succeeded', created_at, null))        as paid_at

from payments
group by order_id
