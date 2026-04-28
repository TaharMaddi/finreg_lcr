{{ config(materialized='view') }}


SELECT
    CAST(flow_id AS VARCHAR) AS flow_id, 
    CAST(counterparty_id AS VARCHAR) AS counterparty_id, 
    CAST(flow_type AS VARCHAR) AS flow_type, 
    CAST(flow_direction AS VARCHAR) AS flow_direction, 
    CAST(amount AS BIGINT) AS amount, 
    CAST(currency AS VARCHAR) AS currency,
    CAST(maturity_days AS INTEGER) AS maturity_days,
    CAST(reporting_date AS DATE) AS reporting_date,
    CURRENT_TIMESTAMP() as INSERTED_AT
FROM {{ source('raw', 'raw_cash_flows')}}