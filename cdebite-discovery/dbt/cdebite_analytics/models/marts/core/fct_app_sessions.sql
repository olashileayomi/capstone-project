-- One row per app session: the ordering funnel.
-- Funnel: count sessions with reached_<step> = true per step, or group by
-- furthest_funnel_step / dropped_off_after.

select
    session_id,
    user_id,
    order_id,
    restaurant_id,
    promo_code,
    to_number(to_char(session_started_at::date, 'YYYYMMDD'))               as session_date_key,
    session_started_at,
    session_ended_at,
    session_duration_seconds,
    device_platform,
    app_version,
    city,
    event_count,
    reached_app_opened,
    reached_restaurant_viewed,
    reached_item_added,
    reached_checkout_started,
    reached_order_placed,
    furthest_funnel_step,
    is_converted,
    dropped_off_after,
    checkout_cart_value,
    checkout_item_count,
    max_ingestion_lag_seconds

from {{ ref('int_app_sessions') }}
