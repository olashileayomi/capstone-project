-- One row per calendar day, for slicing facts by day, week, month and
-- weekday. Covers 2025-2027; widen date_spine_start / date_spine_days if the
-- data grows past that.

{% set date_spine_start = '2025-01-01' %}
{% set date_spine_days = 1095 %}

with days as (

    select dateadd('day', row_number() over (order by seq4()) - 1,
                   '{{ date_spine_start }}'::date)                         as date_day
    from table(generator(rowcount => {{ date_spine_days }}))

)

select
    date_day,
    to_number(to_char(date_day, 'YYYYMMDD'))                               as date_key,
    year(date_day)                                                         as year,
    quarter(date_day)                                                      as quarter,
    month(date_day)                                                        as month,
    monthname(date_day)                                                    as month_name,
    weekofyear(date_day)                                                   as week_of_year,
    date_trunc('week', date_day)::date                                     as week_start_date,
    dayofweekiso(date_day)                                                 as day_of_week,
    dayname(date_day)                                                      as day_name,
    dayofweekiso(date_day) in (6, 7)                                       as is_weekend

from days
