-- One row per order: how long each stage took and, for late deliveries,
-- which stage was most to blame.
--
-- Stages (minutes):
--   acceptance   placed     -> preparing   restaurant accepts the order
--   preparation  preparing  -> picked_up   cooking plus waiting for the courier
--   transit      picked_up  -> delivered   courier on the road
--
-- Overruns compare each stage with a benchmark: preparation with the
-- restaurant's own avg_prep_time_mins; acceptance and transit with the city
-- median. A late order's primary_delay_reason is the stage with the largest
-- overrun; a transit delay outside any courier shift is a shift coverage gap;
-- a late order with no stage over benchmark during peak hours is congestion.

with orders as (

    select * from {{ ref('stg_supabase__orders') }}

),

restaurants as (

    select restaurant_id, city, cuisine_type, avg_prep_time_mins
    from {{ ref('stg_supabase__restaurants') }}

),

order_shift as (

    select order_id, is_within_courier_shift, is_peak_hour, placed_at_local, placed_hour_local
    from {{ ref('int_orders__courier_shift') }}

),

gps as (

    select order_id, route_distance_km
    from {{ ref('int_orders__gps_route') }}

),

stages as (

    select
        orders.order_id,
        orders.order_status,
        restaurants.city,
        restaurants.cuisine_type,
        order_shift.placed_at_local,
        order_shift.placed_hour_local,
        dayname(order_shift.placed_at_local)                                    as placed_day_local,
        order_shift.is_peak_hour,
        order_shift.is_within_courier_shift,
        datediff('second', orders.placed_at, orders.preparing_at) / 60.0       as minutes_to_accept,
        datediff('second', orders.preparing_at, orders.picked_up_at) / 60.0    as minutes_preparing,
        datediff('second', orders.picked_up_at, orders.delivered_at) / 60.0    as minutes_in_transit,
        datediff('second', orders.placed_at, orders.delivered_at) / 60.0       as minutes_to_deliver,
        restaurants.avg_prep_time_mins,
        gps.route_distance_km,
        case
            when orders.cancelled_at is null then null
            when orders.picked_up_at is not null then 'after_pickup'
            when orders.preparing_at is not null then 'during_preparation'
            else 'before_preparation'
        end                                                                     as cancellation_stage,
        datediff('second', orders.placed_at, orders.cancelled_at) / 60.0       as minutes_to_cancel

    from orders
    left join restaurants using (restaurant_id)
    left join order_shift using (order_id)
    left join gps using (order_id)

),

benchmarked as (

    select
        *,
        minutes_to_deliver > {{ var('late_delivery_minutes') }}                as is_late,
        minutes_preparing - avg_prep_time_mins                                  as prep_overrun_minutes,
        minutes_to_accept
            - median(minutes_to_accept) over (partition by city)                as acceptance_overrun_minutes,
        minutes_in_transit
            - median(minutes_in_transit) over (partition by city)               as transit_overrun_minutes,
        round(route_distance_km / nullif(minutes_in_transit / 60.0, 0), 1)      as transit_speed_kmh

    from stages

)

select
    order_id,
    order_status,
    city,
    cuisine_type,
    placed_at_local,
    placed_hour_local,
    placed_day_local,
    is_peak_hour,
    is_within_courier_shift,
    round(minutes_to_accept, 1)                                                 as minutes_to_accept,
    round(minutes_preparing, 1)                                                 as minutes_preparing,
    round(minutes_in_transit, 1)                                                as minutes_in_transit,
    round(minutes_to_deliver, 1)                                                as minutes_to_deliver,
    avg_prep_time_mins,
    round(prep_overrun_minutes, 1)                                              as prep_overrun_minutes,
    round(acceptance_overrun_minutes, 1)                                        as acceptance_overrun_minutes,
    round(transit_overrun_minutes, 1)                                           as transit_overrun_minutes,
    route_distance_km,
    transit_speed_kmh,
    is_late,
    case
        when not is_late or is_late is null then null
        when greatest(coalesce(prep_overrun_minutes, 0),
                      coalesce(acceptance_overrun_minutes, 0),
                      coalesce(transit_overrun_minutes, 0)) <= 0
            then iff(is_peak_hour, 'peak_hour_congestion', 'no_single_stage')
        when coalesce(transit_overrun_minutes, 0) >= coalesce(prep_overrun_minutes, 0)
         and coalesce(transit_overrun_minutes, 0) >= coalesce(acceptance_overrun_minutes, 0)
            then iff(is_within_courier_shift, 'courier_transit', 'shift_coverage_gap')
        when coalesce(prep_overrun_minutes, 0) >= coalesce(acceptance_overrun_minutes, 0)
            then 'restaurant_preparation'
        else 'order_acceptance'
    end                                                                         as primary_delay_reason,
    cancellation_stage,
    round(minutes_to_cancel, 1)                                                 as minutes_to_cancel

from benchmarked
