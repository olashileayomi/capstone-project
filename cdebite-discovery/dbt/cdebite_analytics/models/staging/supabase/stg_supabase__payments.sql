-- One row per payment attempt (retries are separate rows with their own
-- payment_id and attempt_number): the latest version by updated_at.

with source as (

    select * from {{ source('supabase', 'payments') }}

),

cleaned as (

    select
        {{ clean_uuid(field('payment_id')) }}                       as payment_id,
        {{ clean_uuid(field('order_id')) }}                         as order_id,
        {{ clean_code(field('payment_method')) }}                   as payment_method,
        {{ clean_code(field('payment_status')) }}                   as payment_status,
        {{ field('amount') }}::number(12, 2)                        as amount,
        upper({{ clean_text(field('currency')) }})                  as currency,
        {{ clean_text(field('provider_txn_ref')) }}                 as provider_txn_ref,
        {{ field('attempt_number') }}::integer                      as attempt_number,
        {{ variant_ts(field('created_at')) }}                       as created_at,
        {{ variant_ts(field('updated_at')) }}                       as updated_at,
        _loaded_at,
        _batch_id,
        _file_row_number

    from source

)

select * exclude (_file_row_number)
from cleaned
qualify row_number() over (
    partition by payment_id
    order by updated_at desc, _loaded_at desc, _file_row_number desc
) = 1
