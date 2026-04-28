{{ config(materialized='view') }}


SELECT
    CAST(counterparty_id AS VARCHAR) AS counterparty_id, 
    CAST(name AS VARCHAR) AS name,
    CAST(type AS VARCHAR) AS type,
    CAST(rating AS VARCHAR) AS rating,
    CAST(country AS VARCHAR) AS country,
    CURRENT_TIMESTAMP() as INSERTED_AT
FROM {{ source('raw', 'raw_counterparties')}}