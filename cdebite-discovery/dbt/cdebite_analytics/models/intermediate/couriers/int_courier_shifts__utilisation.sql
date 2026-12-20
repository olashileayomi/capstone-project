-- One row per courier shift: what it cost and how busy it was.
-- Pay = base_hourly_rate x shift hours + peak_bonus_per_order for every
-- delivered peak-hour order. Shifts with no deliveries are still paid, which
-- is the cost of covering hours with little demand.

with shifts as (

    select * from {{ ref('stg_gsheets__courier_shifts_incentives') }}

),

delivered_orders as (

    select order_shift.shift_id, order_shift.is_peak_hour
    from {{ ref('int_orders__courier_shift') }} as order_shift
    inner join {{ ref('stg_supabase__orders') }} as orders using (order_id)
    where orders.delivered_at is not null
      and order_shift.shift_id is not null

),

orders_per_shift as (

    select
        shift_id,
        count(*)                                as orders_delivered,
        count_if(is_peak_hour)                  as peak_orders_delivered
    from delivered_orders
    group by shift_id

)

select
    shifts.shift_id,
    shifts.courier_id,
    shifts.city,
    shifts.vehicle_type,
    shifts.shift_start_at,
    shifts.shift_end_at,
    shifts.shift_hours,
    shifts.base_hourly_rate,
    shifts.peak_bonus_per_order,
    coalesce(orders_per_shift.orders_delivered, 0)                          as orders_delivered,
    coalesce(orders_per_shift.peak_orders_delivered, 0)                     as peak_orders_delivered,
    round(shifts.base_hourly_rate * shifts.shift_hours, 2)                  as base_pay,
    round(shifts.peak_bonus_per_order
          * coalesce(orders_per_shift.peak_orders_delivered, 0), 2)         as peak_bonus_pay,
    base_pay + peak_bonus_pay                                               as total_pay,
    round(coalesce(orders_per_shift.orders_delivered, 0) / shifts.shift_hours, 2)
                                                                            as orders_per_hour,
    round(div0null(base_pay + peak_bonus_pay, orders_per_shift.orders_delivered), 2)
                                                                            as pay_per_delivered_order

from shifts
left join orders_per_shift using (shift_id)
