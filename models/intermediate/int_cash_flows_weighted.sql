
{{ config(materialized='view') }}

SELECT
    cf.flow_id,
    cf.counterparty_id,
    cf.flow_type,
    cf.flow_direction,
    cf.amount,
    weights.run_off_rate_pct,    
    CAST(
        CASE
            WHEN cf.flow_direction = 'outflow' THEN amount * weights.run_off_rate_pct / 100
            WHEN cf.flow_direction = 'inflow' THEN amount * weights.inflow_rate_pct / 100
        END 
    AS NUMBER(38,2)) AS weighted_amount,
    cf.currency,
    cf.maturity_days,
    cf.reporting_date,
    CURRENT_TIMESTAMP() AS calculated_at
FROM {{ ref('stg_cash_flows') }} cf
JOIN {{ ref('ref_basel_weights') }} weights
    ON cf.flow_type = weights.asset_class
WHERE weights.run_off_rate_pct IS NOT NULL 
    OR weights.inflow_rate_pct IS NOT NULL