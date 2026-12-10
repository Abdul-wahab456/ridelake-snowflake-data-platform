{#
  dbt's default would name schemas "<target schema>_<custom schema>" (e.g. GOLD_MARTS).
  RideLake wants every model in exactly the schema it names, so this override returns:
    custom schema set on the model  -> that schema
    nothing set                     -> the target's schema (GOLD)
#}
{% macro generate_schema_name(custom_schema_name, node) -%}
    {%- if custom_schema_name is none -%}
        {{ target.schema }}
    {%- else -%}
        {{ custom_schema_name | trim | upper }}
    {%- endif -%}
{%- endmacro %}
