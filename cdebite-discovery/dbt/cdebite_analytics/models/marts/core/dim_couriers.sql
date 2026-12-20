-- One row per courier, with their shift pattern and pay rates.

with couriers as (

    select * from {{ ref('stg_supabase__couriers') }}

),

shift_stats as (

    select
        courier_id,
        count(*)                                                           as total_shifts,
        sum(shift_hours)                                                   as total_shift_hours,
        round(avg(base_hourly_rate), 2)                                    as avg_base_hourly_rate,
        round(avg(peak_bonus_per_order), 2)                                as avg_peak_bonus_per_order,
        sum(orders_delivered)                                              as orders_delivered_on_shift,
        sum(total_pay)                                                     as total_shift_pay

    from {{ ref('int_courier_shifts__utilisation') }}
    group by courier_id

)

select
    couriers.courier_id,
    couriers.full_name,
    couriers.phone_number,
    couriers.city,
    couriers.vehicle_type,
    couriers.created_at,
    coalesce(shift_stats.total_shifts, 0)                                  as total_shifts,
    coalesce(shift_stats.total_shift_hours, 0)                             as total_shift_hours,
    shift_stats.avg_base_hourly_rate,
    shift_stats.avg_peak_bonus_per_order,
    coalesce(shift_stats.orders_delivered_on_shift, 0)                     as orders_delivered_on_shift,
    coalesce(shift_stats.total_shift_pay, 0)                               as total_shift_pay

from couriers
left join shift_stats using (courier_id)
