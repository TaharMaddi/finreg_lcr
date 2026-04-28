{{ config(materialized='table') }}

WITH HQLA_BY_LEVEL AS(
    SELECT
        reporting_date,
        level,
        SUM(hqla_weighted_amount) AS total_weighted_amount
    FROM {{ ref('int_hqla_weighted')}}
    GROUP BY reporting_date, level
),
cash_flows_agg AS (
    SELECT
        reporting_date,
        flow_direction,
        SUM(weighted_amount) AS total_weighted_amount
    FROM {{ ref('int_cash_flows_weighted') }}
    GROUP BY reporting_date, flow_direction
),
hqla_pivoted AS (
    SELECT
        reporting_date,
        SUM(CASE WHEN level = 'L1' THEN total_weighted_amount ELSE 0 END) AS hqla_l1,
        SUM(CASE WHEN level = 'L2A' THEN total_weighted_amount ELSE 0 END) AS hqla_l2a,
        SUM(CASE WHEN level = 'L2B' THEN total_weighted_amount ELSE 0 END) AS hqla_l2b
    FROM hqla_by_level
    GROUP BY reporting_date
),
cash_flows_pivoted AS (
    SELECT
        reporting_date,
        SUM(CASE WHEN flow_direction = 'outflow' THEN total_weighted_amount ELSE 0 END) AS total_outflows,
        SUM(CASE WHEN flow_direction = 'inflow' THEN total_weighted_amount ELSE 0 END) AS total_inflows
    FROM cash_flows_agg
    GROUP BY reporting_date
)

SELECT
    -- HQLA
    hqla_pivoted.reporting_date,
    hqla_l1,
    hqla_l2a,
    hqla_l2b,
    hqla_l1 + hqla_l2a + hqla_l2b AS total_hqla,

    -- Cash flows
    total_outflows,
    total_inflows,
    LEAST(total_inflows, 0.75 * total_outflows) AS inflows_capped,
    total_outflows - LEAST(total_inflows, 0.75 * total_outflows) AS net_cash_outflows,

    -- LCR
    CAST((hqla_l1 + hqla_l2a + hqla_l2b) / 
        NULLIF(total_outflows - LEAST(total_inflows, 0.75 * total_outflows), 0) 
        AS NUMBER(10, 4)) AS lcr_ratio,
    
    CAST((hqla_l1 + hqla_l2a + hqla_l2b) / 
        NULLIF(total_outflows - LEAST(total_inflows, 0.75 * total_outflows), 0) * 100
        AS NUMBER(10, 2)) AS lcr_pct,

    -- Compliance
    CASE 
        WHEN (hqla_l1 + hqla_l2a + hqla_l2b) / 
            NULLIF(total_outflows - LEAST(total_inflows, 0.75 * total_outflows), 0) >= 1 
        THEN TRUE 
        ELSE FALSE 
    END AS is_compliant,

    CURRENT_TIMESTAMP() AS calculated_at
FROM hqla_pivoted
JOIN cash_flows_pivoted ON hqla_pivoted.reporting_date = cash_flows_pivoted.reporting_date