-- One row per support ticket, from the latest snapshot of the sheet.
-- order_id is entered by hand: values such as '#C2C37A5D-...' are cleaned to
-- the lower-case UUID used everywhere else, and the original is kept in
-- order_id_raw so unmatched tickets can be traced.

with latest_snapshot as (

    select *
    from {{ source('gsheets', 'support_refunds_disputes') }}
    qualify _loaded_at = max(_loaded_at) over ()

),

cleaned as (

    select
        upper({{ clean_text(field('ticket_id')) }})                 as ticket_id,
        {{ clean_uuid(field('order_id')) }}                         as order_id,
        {{ clean_text(field('order_id')) }}                         as order_id_raw,
        {{ clean_code(field('reason')) }}                           as reason,
        {{ parse_number(field('refund_amount')) }}                  as refund_amount,
        {{ clean_code(field('status')) }}                           as status,
        {{ parse_ts(field('created_at')) }}                         as created_at,
        _loaded_at,
        _batch_id,
        _file_row_number

    from latest_snapshot

)

select * exclude (_file_row_number)
from cleaned
qualify row_number() over (partition by ticket_id order by _file_row_number) = 1
