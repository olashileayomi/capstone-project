-- One row per delivered order: what the courier's time on it cost.
--
-- Couriers are paid by the hour, so an order is charged for the time the
-- courier spent on it (picked up -> delivered) at the courier's hourly rate,
-- plus the shift's peak bonus when a peak-hour order was delivered on shift.
-- Paid shift hours with no order to deliver are a capacity cost, not an
-- order cost: they are reported in int_courier_shifts__utilisation.
--
-- Hourly rate used, in order of preference (kept in courier_cost_method):
--   shift_rate             the shift the order was picked up in
--   courier_average_rate   no shift covers the order: the courier's average
--                          base rate across their shifts
--   city_average_rate      the courier has no shifts at all: the city average

with delivered as (

    select
        orders.order_id,
        orders.courier_id,
        couriers.city,
        order_shift.shift_id,
        order_shift.is_peak_hour,
        datediff('second', orders.picked_up_at, orders.delivered_at) / 60.0  as minutes_on_order

    from {{ ref('stg_supabase__orders') }} as orders
    inner join {{ ref('int_orders__courier_shift') }} as order_shift
        on order_shift.order_id = orders.order_id
    left join {{ ref('stg_supabase__couriers') }} as couriers
        on couriers.courier_id = orders.courier_id
    where orders.delivered_at is not null

),

shifts as (

    select shift_id, courier_id, city, base_hourly_rate, peak_bonus_per_order
    from {{ ref('stg_gsheets__courier_shifts_incentives') }}

),

courier_rates as (

    select courier_id, avg(base_hourly_rate) as avg_hourly_rate
    from shifts
    group by courier_id

),

city_rates as (

    select city, avg(base_hourly_rate) as avg_hourly_rate
    from shifts
    group by city

),

costed as (

    select
        delivered.order_id,
        delivered.shift_id,
        delivered.minutes_on_order,
        coalesce(shifts.base_hourly_rate,
                 courier_rates.avg_hourly_rate,
                 city_rates.avg_hourly_rate)                                as hourly_rate,
        case
            when shifts.base_hourly_rate is not null then 'shift_rate'
            when courier_rates.avg_hourly_rate is not null then 'courier_average_rate'
            when city_rates.avg_hourly_rate is not null then 'city_average_rate'
        end                                                                 as courier_cost_method,
        -- the peak bonus is a shift incentive, so only on-shift orders earn it
        iff(delivered.is_peak_hour and shifts.shift_id is not null,
            shifts.peak_bonus_per_order, 0)                                 as peak_bonus

    from delivered
    left join shifts        on shifts.shift_id = delivered.shift_id
    left join courier_rates on courier_rates.courier_id = delivered.courier_id
    left join city_rates    on city_rates.city = delivered.city

)

select
    order_id,
    shift_id,
    round(minutes_on_order, 1)                                              as minutes_on_order,
    round(hourly_rate, 2)                                                   as hourly_rate,
    round(hourly_rate * minutes_on_order / 60, 2)                           as time_cost,
    peak_bonus,
    round(hourly_rate * minutes_on_order / 60, 2) + peak_bonus              as courier_cost,
    courier_cost_method

from costed
