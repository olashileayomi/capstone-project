-- One row per order: the courier shift it was handled in (if any) and whether
-- it was placed in a peak hour.
--
-- An order belongs to a shift when its courier picked it up during that
-- shift (orders not yet picked up use the time they were placed). Shifts
-- run 08:00-03:00 while orders arrive around the clock, so many orders fall
-- outside any shift: that is the shift coverage gap the business asked about.
-- Peak hours are judged in local (Lisbon) time; see vars in dbt_project.yml.

with orders as (

    select order_id, courier_id, placed_at, picked_up_at
    from {{ ref('stg_supabase__orders') }}

),

shifts as (

    select * from {{ ref('stg_gsheets__courier_shifts_incentives') }}

)

select
    orders.order_id,
    orders.courier_id,
    shifts.shift_id,
    shifts.shift_id is not null                                         as is_within_courier_shift,
    convert_timezone('UTC', '{{ var("local_timezone") }}', orders.placed_at)
                                                                        as placed_at_local,
    hour(placed_at_local)                                               as placed_hour_local,
    placed_hour_local in ({{ var('peak_hours_local') | join(', ') }})    as is_peak_hour

from orders
left join shifts
    on  shifts.courier_id = orders.courier_id
    and coalesce(orders.picked_up_at, orders.placed_at) >= shifts.shift_start_at
    and coalesce(orders.picked_up_at, orders.placed_at) <  shifts.shift_end_at
-- shifts do not overlap today; this keeps one row per order if they ever do
qualify row_number() over (partition by orders.order_id order by shifts.shift_start_at) = 1
