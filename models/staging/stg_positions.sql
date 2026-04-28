{{ config(materialized='view') }}

SELECT
    CAST(position_id AS VARCHAR) AS position_id, 
    CAST(counterparty_id AS VARCHAR) AS counterparty_id, 
    CAST(asset_class AS VARCHAR) AS asset_class,
    CAST(nominal_amount AS BIGINT) AS nominal_amount,
    CAST(currency AS VARCHAR) AS currency,
    CAST(reporting_date AS DATE) AS reporting_date,
    CURRENT_TIMESTAMP() as INSERTED_AT
FROM {{ source('raw', 'raw_positions')}}