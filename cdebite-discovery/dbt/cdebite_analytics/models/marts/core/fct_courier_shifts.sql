-- One row per courier shift: hours, pay and deliveries.
-- Use for shift coverage and courier cost: idle shifts (no deliveries) and
-- low orders_per_hour show paid capacity that demand did not use.

select
    shift_id,
    courier_id,
    to_number(to_char(shift_start_at::date, 'YYYYMMDD'))                   as shift_date_key,
    city,
    vehicle_type,
    shift_start_at,
    shift_end_at,
    hour(convert_timezone('UTC', '{{ var("local_timezone") }}', shift_start_at))
                                                                           as shift_start_hour_local,
    shift_hours,
    base_hourly_rate,
    peak_bonus_per_order,
    orders_delivered,
    peak_orders_delivered,
    orders_delivered = 0                                                   as is_idle_shift,
    orders_per_hour,
    base_pay,
    peak_bonus_pay,
    total_pay,
    pay_per_delivered_order

from {{ ref('int_courier_shifts__utilisation') }}
