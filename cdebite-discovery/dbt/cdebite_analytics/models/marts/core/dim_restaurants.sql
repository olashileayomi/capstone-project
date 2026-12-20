-- One row per restaurant, with its current commission terms.
-- Historical commission rates live on each order in fct_orders.

with restaurants as (

    select * from {{ ref('stg_supabase__restaurants') }}

),

current_contract as (

    select restaurant_id, contract_id, commission_pct, effective_from
    from {{ ref('stg_gsheets__restaurant_commission_contracts') }}
    where is_current
    qualify row_number() over (partition by restaurant_id order by effective_from desc) = 1

)

select
    restaurants.restaurant_id,
    restaurants.restaurant_name,
    restaurants.cuisine_type,
    restaurants.city,
    restaurants.street_address,
    restaurants.latitude,
    restaurants.longitude,
    restaurants.avg_prep_time_mins,
    restaurants.is_active,
    restaurants.created_at,
    current_contract.contract_id                                           as current_contract_id,
    current_contract.commission_pct                                        as current_commission_pct,
    current_contract.effective_from                                        as current_contract_since

from restaurants
left join current_contract using (restaurant_id)
