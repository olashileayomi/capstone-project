-- One row per restaurant commission contract, from the latest snapshot.
-- Contracts are date ranges per restaurant; effective_to = 2099-12-31 marks
-- the contract that is still running (is_current).

with latest_snapshot as (

    select *
    from {{ source('gsheets', 'restaurant_commission_contracts') }}
    qualify _loaded_at = max(_loaded_at) over ()

),

cleaned as (

    select
        upper({{ clean_text(field('contract_id')) }})               as contract_id,
        {{ clean_uuid(field('restaurant_id')) }}                    as restaurant_id,
        {{ clean_text(field('restaurant_name')) }}                  as restaurant_name,
        {{ parse_number(field('commission_pct'), 5, 2) }}           as commission_pct,
        {{ parse_number(field('onboarding_fee')) }}                 as onboarding_fee,
        {{ parse_ts(field('effective_from')) }}::date               as effective_from,
        {{ parse_ts(field('effective_to')) }}::date                 as effective_to,
        _loaded_at,
        _batch_id,
        _file_row_number

    from latest_snapshot

)

select
    contract_id,
    restaurant_id,
    restaurant_name,
    commission_pct,
    onboarding_fee,
    effective_from,
    effective_to,
    effective_to >= '2099-12-31'::date                              as is_current,
    _loaded_at,
    _batch_id

from cleaned
qualify row_number() over (partition by contract_id order by _file_row_number) = 1
