{#
  surrogate_key(['vendor_code', 'trip_id'])  ->  one MD5 text value per combination.

  Why: a star schema joins facts to dimensions on ONE simple key column. Business keys are
  often several columns (vendor + trip + leg) and can collide between vendors; the hash makes
  one short, stable key. The same inputs always give the same key, so a fact can compute a
  dimension's key on its own, without looking it up.
  NULL becomes '~' so that (A, NULL) and (NULL, A) do not give the same key.
#}
{% macro surrogate_key(columns) -%}
    md5(concat_ws('|'
    {%- for col in columns %}, coalesce(cast({{ col }} as varchar), '~'){% endfor -%}
    ))
{%- endmacro %}
