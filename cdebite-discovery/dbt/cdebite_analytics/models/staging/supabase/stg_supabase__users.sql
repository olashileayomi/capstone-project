-- One row per user: the latest version by updated_at across all loads.

with source as (

    select * from {{ source('supabase', 'users') }}

),

cleaned as (

    select
        {{ clean_uuid(field('user_id')) }}                          as user_id,
        {{ clean_text(field('full_name')) }}                        as full_name,
        -- emails: trimmed, lower-cased and with inner spaces removed
        lower(replace({{ clean_text(field('email')) }}, ' ', ''))   as email,
        {{ clean_text(field('phone_number')) }}                     as phone_number,
        {{ clean_city(field('city')) }}                             as city,
        {{ clean_code(field('account_status')) }}                   as account_status,
        {{ variant_ts(field('signup_at')) }}                        as signup_at,
        {{ variant_ts(field('updated_at')) }}                       as updated_at,
        _loaded_at,
        _batch_id,
        _file_row_number

    from source

)

select
    user_id,
    full_name,
    email,
    regexp_like(email, '^[a-z0-9._%+-]+@[a-z0-9.-]+\\.[a-z]{2,}$')  as is_valid_email,
    phone_number,
    city,
    account_status,
    signup_at,
    updated_at,
    _loaded_at,
    _batch_id

from cleaned
qualify row_number() over (
    partition by user_id
    order by updated_at desc, _loaded_at desc, _file_row_number desc
) = 1
