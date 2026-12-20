{{ config(materialized='table') }}

-- One row per app session: how far the user got through the ordering funnel.
--
-- Funnel steps, in order:
--   1 app_opened  2 restaurant_viewed  3 item_added  4 checkout_started  5 order_placed
--
-- furthest_funnel_step is the deepest step reached; dropped_off_after names
-- the last step for sessions that did not place an order.

with events as (

    select * from {{ ref('stg_s3__app_events') }}

),

sessions as (

    select
        session_id,
        max(user_id)                                                    as user_id,
        max(order_id)                                                   as order_id,
        max(restaurant_id)                                              as restaurant_id,
        max(promo_code)                                                 as promo_code,
        max(device_platform)                                            as device_platform,
        max(app_version)                                                as app_version,
        max(city)                                                       as city,
        min(event_timestamp)                                            as session_started_at,
        max(event_timestamp)                                            as session_ended_at,
        count(*)                                                        as event_count,
        count_if(event_name = 'app_opened') > 0                         as reached_app_opened,
        count_if(event_name = 'restaurant_viewed') > 0                  as reached_restaurant_viewed,
        count_if(event_name = 'item_added') > 0                         as reached_item_added,
        count_if(event_name = 'checkout_started') > 0                   as reached_checkout_started,
        count_if(event_name = 'order_placed') > 0                       as reached_order_placed,
        max(case event_name
                when 'app_opened'        then 1
                when 'restaurant_viewed' then 2
                when 'item_added'        then 3
                when 'checkout_started'  then 4
                when 'order_placed'      then 5
            end)                                                        as furthest_funnel_step,
        max(iff(event_name = 'checkout_started',
                event_properties:cart_value::number(12, 2), null))      as checkout_cart_value,
        max(iff(event_name = 'checkout_started',
                event_properties:item_count::integer, null))            as checkout_item_count,
        max(ingestion_lag_seconds)                                      as max_ingestion_lag_seconds

    from events
    group by session_id

)

select
    *,
    datediff('second', session_started_at, session_ended_at)            as session_duration_seconds,
    reached_order_placed                                                as is_converted,
    case
        when reached_order_placed then null
        else decode(furthest_funnel_step,
                    1, 'app_opened', 2, 'restaurant_viewed',
                    3, 'item_added', 4, 'checkout_started')
    end                                                                 as dropped_off_after

from sessions
