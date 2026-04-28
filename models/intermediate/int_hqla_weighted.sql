{{ config(materialized='view') }}

SELECT 
    positions.* EXCLUDE (inserted_at),
    weights.level,
    weights.haircut_pct,
    CAST(positions.nominal_amount * (1 - weights.haircut_pct / 100) AS NUMBER(38, 2)) AS hqla_weighted_amount
FROM {{ ref('stg_positions') }} positions
JOIN {{ ref('ref_basel_weights') }} weights
    ON positions.asset_class = weights.asset_class
WHERE weights.haircut_pct IS NOT NULL