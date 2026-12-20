-- One row per order: the restaurant commission contract in force on the day
-- the order was placed, and the commission it earns the platform.
-- Contracts change over time (date ranges per restaurant), so the rate is
-- looked up by date rather than taken from the latest contract.

with orders as (

    select order_id, restaurant_id, subtotal_amount, placed_at
    from {{ ref('stg_supabase__orders') }}

),

contracts as (

    select * from {{ ref('stg_gsheets__restaurant_commission_contracts') }}

)

select
    orders.order_id,
    contracts.contract_id,
    contracts.commission_pct,
    round(orders.subtotal_amount * contracts.commission_pct / 100, 2)   as commission_amount,
    contracts.contract_id is not null                                   as has_commission_contract

from orders
left join contracts
    on  contracts.restaurant_id = orders.restaurant_id
    and orders.placed_at::date between contracts.effective_from and contracts.effective_to
-- guard against overlapping contracts: the most recently started one wins
qualify row_number() over (
    partition by orders.order_id
    order by contracts.effective_from desc nulls last
) = 1
