{#
  Build models in the exact schema set by +schema (RAW / STAGING /
  INTERMEDIATE / MARTS, created by Terraform) instead of dbt's default
  <target_schema>_<custom_schema>. The transform role has no CREATE SCHEMA.
#}
{% macro generate_schema_name(custom_schema_name, node) -%}
    {%- if custom_schema_name is none -%}
        {{ target.schema }}
    {%- else -%}
        {{ custom_schema_name | trim | upper }}
    {%- endif -%}
{%- endmacro %}
