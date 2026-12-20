{{ config(materialized='table') }}

-- One row per order with GPS pings: the route the courier drove.
-- Distance is the sum of straight-line (haversine) distances between
-- consecutive pings, so it slightly understates the road distance.
-- Built as a table: the window over ~80k pings is the costliest step here.

with pings as (

    select order_id, ping_timestamp, latitude, longitude, speed_kmh, accuracy_m, battery_pct
    from {{ ref('stg_s3__driver_gps_pings') }}
    where order_id is not null

),

legs as (

    select
        *,
        haversine(
            lag(latitude)  over (partition by order_id order by ping_timestamp),
            lag(longitude) over (partition by order_id order by ping_timestamp),
            latitude,
            longitude
        )                                                       as leg_km
    from pings

)

select
    order_id,
    count(*)                                                    as gps_ping_count,
    min(ping_timestamp)                                         as first_ping_at,
    max(ping_timestamp)                                         as last_ping_at,
    round(sum(leg_km), 3)                                       as route_distance_km,
    round(avg(speed_kmh), 1)                                    as avg_speed_kmh,
    round(max(speed_kmh), 1)                                    as max_speed_kmh,
    round(avg(accuracy_m), 1)                                   as avg_gps_accuracy_m,
    count_if(accuracy_m > 50)                                   as low_accuracy_pings,
    min(battery_pct)                                            as min_battery_pct

from legs
group by order_id
