{#
  Helpers shared by the staging models. RAW tables hold each source row in a
  VARIANT column called RECORD, so every field is read as record:<field>.
  All timestamps are returned as TIMESTAMP_NTZ in UTC.
#}

{# A field from the RAW record, e.g. {{ field('order_id') }} -> record:"order_id" #}
{% macro field(name) -%}
    record:"{{ name }}"
{%- endmacro %}


{# Text: trimmed, empty -> null #}
{% macro clean_text(expr) -%}
    nullif(trim({{ expr }}::string), '')
{%- endmacro %}


{# Lower-case code values such as statuses and categories #}
{% macro clean_code(expr) -%}
    lower({{ clean_text(expr) }})
{%- endmacro %}


{# UUIDs: lower-case, and drop anything that is not hex or '-' (e.g. '#C2C3...') #}
{% macro clean_uuid(expr) -%}
    nullif(regexp_replace(lower(trim({{ expr }}::string)), '[^0-9a-f-]', ''), '')
{%- endmacro %}


{# City names: 'lisbon ' -> 'Lisbon'; 'all' -> 'ALL' (used by promos for every city) #}
{% macro clean_city(expr) -%}
    case
        when upper({{ clean_text(expr) }}) = 'ALL' then 'ALL'
        else initcap({{ clean_text(expr) }})
    end
{%- endmacro %}


{# Typed timestamp from Parquet (Supabase, S3) -> UTC TIMESTAMP_NTZ #}
{% macro variant_ts(expr) -%}
    convert_timezone('UTC', {{ expr }}::timestamp_tz)::timestamp_ntz
{%- endmacro %}


{#
  Timestamp held as text (Google Sheets). ISO and Snowflake's AUTO formats
  first, then day-first formats, as used in Portugal.
#}
{% macro parse_ts(expr) -%}
    coalesce(
        try_to_timestamp_ntz({{ clean_text(expr) }}),
        try_to_timestamp_ntz({{ clean_text(expr) }}, 'DD/MM/YYYY HH24:MI:SS'),
        try_to_timestamp_ntz({{ clean_text(expr) }}, 'DD/MM/YYYY HH24:MI'),
        try_to_timestamp_ntz({{ clean_text(expr) }}, 'DD/MM/YYYY'),
        try_to_timestamp_ntz({{ clean_text(expr) }}, 'DD-MM-YYYY HH24:MI:SS'),
        try_to_timestamp_ntz({{ clean_text(expr) }}, 'DD-MM-YYYY')
    )
{%- endmacro %}


{# Number held as text: strips currency signs, '%' and spaces, then casts #}
{% macro parse_number(expr, precision=18, scale=2) -%}
    try_to_decimal(
        nullif(regexp_replace({{ expr }}::string, '[^0-9.-]', ''), ''),
        {{ precision }}, {{ scale }}
    )
{%- endmacro %}
