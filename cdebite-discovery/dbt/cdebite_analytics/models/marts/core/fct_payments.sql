-- One row per payment attempt, including failed retries.
-- Use for payment reliability: failure rates by method, retries per order,
-- time from first attempt to success.

with payments as (

    select * from {{ ref('stg_supabase__payments') }}

),

orders as (

    select order_id, user_id, placed_at
    from {{ ref('stg_supabase__orders') }}

)

select
    payments.payment_id,
    payments.order_id,
    orders.user_id,
    to_number(to_char(payments.created_at::date, 'YYYYMMDD'))              as payment_date_key,
    payments.payment_method,
    payments.payment_status,
    payments.payment_status = 'succeeded'                                  as is_successful,
    payments.attempt_number,
    payments.attempt_number > 1                                            as is_retry,
    payments.amount,
    payments.currency,
    payments.provider_txn_ref,
    payments.created_at,
    payments.updated_at,
    datediff('second', orders.placed_at, payments.created_at)              as seconds_after_order_placed

from payments
left join orders using (order_id)
