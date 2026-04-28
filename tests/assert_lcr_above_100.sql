-- Ce test échoue si une ligne a un LCR < 100%
-- Un résultat vide = test passé
SELECT *
FROM {{ ref('mart_lcr_report') }}
WHERE lcr_pct < 100