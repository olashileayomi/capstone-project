-- One row per promo code and the campaign rules from the marketing sheet.
-- Actual usage and discounts are in fct_orders; compare with these rules
-- through is_promo_eligible_use and is_discount_as_expected.

select
    promo_code,
    campaign_promo_id,
    campaign_name,
    discount_type,
    discount_value,
    min_order_subtotal,
    start_date,
    end_date,
    target_city

from {{ ref('stg_gsheets__marketing_campaigns_promos') }}
