# FinReg LCR , Pipeline de Reporting Réglementaire Bâle III

> **dbt Core + Snowflake** · Liquidity Coverage Ratio · Phase 1

---

## Contexte

Je n'ai pas d'expérience prod sur dbt et Snowflake. Plutôt que de faire un tuto générique, j'ai choisi de construire quelque chose de métier , un pipeline de reporting **LCR (Liquidity Coverage Ratio, Bâle III)** , pour montrer que je comprends ce que je modélise, pas juste la syntaxe.

Cible : clients banking / finance (banques de détail, institutionnels).

---

## Stack

| Outil | Version | Rôle |
|-------|---------|------|
| dbt Core | 1.11 | Transformation & orchestration SQL |
| dbt-snowflake | 1.11.4 | Adaptateur Snowflake |
| Snowflake | Trial | Data warehouse |
| Python | 3.12 | Runtime |
| uv | latest | Gestion de l'environnement virtuel |

Environnement isolé via `uv venv` , choix délibéré pour la reproductibilité et éviter les conflits de dépendances entre projets.

---

## Contexte métier , LCR & Bâle III

Suite à la crise de 2008, le Comité de Bâle a imposé aux banques un ratio de liquidité appelé **LCR (Liquidity Coverage Ratio)**. L'idée : une banque doit être capable de survivre seule à un choc de liquidité sur 30 jours.

```
LCR = HQLA / Net Cash Outflows ≥ 100%
```

### HQLA , High Quality Liquid Assets

Actifs convertibles en cash rapidement, classés en 3 niveaux avec décote (haircut) :

| Niveau | Exemples | Haircut |
|--------|----------|---------|
| L1 | Cash, bons du Trésor, réserves Banque Centrale | 0% |
| L2A | Obligations souveraines AA-, covered bonds | 15% |
| L2B | RMBS, corporate bonds BBB | 25–50% |

### Net Cash Outflows

```
Net Cash Outflows = Total Outflows - min(Total Inflows, 75% × Total Outflows)
```

Le plafond à 75% sur les inflows est réglementaire , même si les entrées sont certaines, on ne peut pas compenser plus de 75% des sorties. Le régulateur reste conservateur.

---

## Architecture Snowflake

### Séparation des rôles dès le départ

Plutôt que d'utiliser `ACCOUNTADMIN` pour dbt, j'ai créé un rôle dédié avec les permissions strictement nécessaires , principe du moindre privilège, non-négociable en prod.

```sql
CREATE ROLE FINREG_DBT_ROLE;
GRANT USAGE ON WAREHOUSE FINREG_LCR_WH TO ROLE FINREG_DBT_ROLE;
GRANT ALL ON DATABASE FINREG_DB TO ROLE FINREG_DBT_ROLE;
```

### Custom schema names

Par défaut, dbt préfixe les schemas avec le schema du profil (`FINREG_SCHEMA_RAW` au lieu de `RAW`). Override via `macros/generate_schema_name.sql` :

```sql
{% macro generate_schema_name(custom_schema_name, node) -%}
    {%- if custom_schema_name is none -%}
        {{ default_schema }}
    {%- else -%}
        {{ custom_schema_name | trim }}
    {%- endif -%}
{%- endmacro %}
```

Résultat : schemas propres et lisibles , `RAW`, `STAGING`, `INTERMEDIATE`, `MARTS`.

---

## Architecture Medallion

```
seeds/                        → RAW
├── raw_positions.csv
├── raw_cash_flows.csv
├── raw_counterparties.csv
└── ref_basel_weights.csv     → référentiel Bâle III (haircuts, run-off rates)

models/staging/               → STAGING
├── stg_positions.sql
├── stg_cash_flows.sql
└── stg_counterparties.sql

models/intermediate/          → INTERMEDIATE
├── int_hqla_weighted.sql
└── int_cash_flows_weighted.sql

models/marts/                 → MARTS
└── mart_lcr_report.sql
```

### RAW , Seeds

Données simulées pour le POC. En prod, ces tables seraient chargées par Fivetran ou Airbyte depuis les systèmes sources (core banking, front office).

### Staging , Typage, nettoyage, rien d'autre

Règle stricte : pas de logique métier dans le staging. Cast des types, renommage des colonnes, ajout d'un `CURRENT_TIMESTAMP()` technique. Une vue 1-1 avec la source.

```sql
SELECT
    CAST(position_id AS VARCHAR) AS position_id,
    CAST(nominal_amount AS BIGINT) AS nominal_amount,
    CAST(reporting_date AS DATE) AS reporting_date,
    CURRENT_TIMESTAMP() AS inserted_at
FROM {{ source('raw', 'raw_positions') }}
```

### Intermediate , Application des règles Bâle III

C'est ici que la logique métier opère.

**`int_hqla_weighted`** , application des haircuts par niveau :
```sql
CAST(nominal_amount * (1 - haircut_pct / 100) AS NUMBER(38, 2)) AS hqla_weighted_amount
```

**`int_cash_flows_weighted`** , pondération par run-off rate (outflows) et inflow rate (inflows) :
```sql
CAST(
    CASE
        WHEN flow_direction = 'outflow' THEN amount * run_off_rate_pct / 100
        WHEN flow_direction = 'inflow'  THEN amount * inflow_rate_pct / 100
    END
AS NUMBER(38, 2)) AS weighted_amount
```

> **Décision : `NUMBER(38,2)` plutôt que `FLOAT`** , FLOAT introduit des erreurs d'arrondi binaires invisibles. Dans un rapport soumis à l'ACPR, même quelques centimes d'écart posent un problème d'audit. Décimal exact obligatoire en finance.

### Mart , LCR final par date de reporting

Le mart expose une ligne par `reporting_date` avec le LCR complet. Construit via 4 CTEs chaînées :

```
hqla_by_level → hqla_pivoted (pivot L1/L2A/L2B)
cash_flows_agg → cash_flows_pivoted (pivot outflow/inflow)
→ JOIN sur reporting_date
→ Calcul LCR + flag is_compliant
```

Protection contre la division par zéro sur `net_cash_outflows` :
```sql
CAST(total_hqla / NULLIF(net_cash_outflows, 0) AS NUMBER(10, 4)) AS lcr_ratio
```

Matérialisé en **table** (pas en vue) , le rapport réglementaire doit être stable et instantané.

---

## Résultat LCR , 2024-01-31

| Métrique | Valeur |
|----------|--------|
| HQLA L1 | 670 M€ |
| HQLA L2A | 297.5 M€ |
| HQLA L2B | 110 M€ |
| **Total HQLA** | **1 077.5 M€** |
| Total Outflows | 240 M€ |
| Total Inflows | 130 M€ |
| Inflows Cappés | 130 M€ (< 75% × 240M = 180M) |
| Net Cash Outflows | 110 M€ |
| **LCR** | **979.55%** |
| Conforme ? | ✅ TRUE |

Minimum réglementaire Bâle III = 100%. Seuil confortable en prod = 120–140%.

---

## Tests dbt

### Generic tests (YAML)

Déclarés dans `models/staging/_models.yml` et `models/marts/_models.yml` :

- `not_null` et `unique` sur les clés primaires
- `accepted_values` sur les colonnes catégorielles (`flow_direction`, `asset_class`, `type`)
- `accepted_values: [true]` sur `is_compliant` , test métier fort

### Singular test métier

`tests/assert_lcr_above_100.sql` , retourne les lignes où `lcr_pct < 100`. Si le résultat est vide, le test passe. En prod, ce test bloque la publication du rapport si la banque est non-conforme.

```sql
SELECT *
FROM {{ ref('mart_lcr_report') }}
WHERE lcr_pct < 100
```

```
dbt test → PASS=14 WARN=0 ERROR=0
```

---

## Learnings & décisions notables

**Inflows vs run-off rates , erreur de modélisation corrigée**
Initialement, les inflows avaient `run_off_rate_pct = null` dans le seed, ce qui les excluait du calcul LCR. Correction : ajout d'une colonne `inflow_rate_pct` séparée dans `ref_basel_weights`. Distinction métier importante , les deux taux sont conceptuellement différents dans Bâle III.

**Snowflake EXCLUDE , pratique mais non portable**
`SELECT * EXCLUDE (inserted_at)` est élégant sur Snowflake mais ne fonctionne pas sur BigQuery ou Postgres. À documenter si le projet doit être multi-cloud.

**uv plutôt que pip + venv classique**
Résolution de dépendances parallèle, lockfile reproductible (`uv.lock`), conflits évités dès le départ. Bonne pratique à systématiser sur tous les projets Python.

**Choix assumé : setup Snowflake manuel.** En prod, la création des databases, warehouses et rôles passerait par **Terraform** (IaC). Ici, j'ai délibérément écarté cette couche pour avancer vite sur la valeur métier, le pipeline dbt et la modélisation LCR. La Phase 2 réintroduira peut-être une approche infrastructure-as-code.

---

## Phase 2, ce qui vient

Orchestration du pipeline dbt via **Airflow + Astronomer Cosmos**.

Objectif : montrer l'évolution naturelle du besoin , d'un pipeline manuel vers un pipeline schedulé, alerté, et observable. Le même projet, le niveau de maturité au-dessus.

```
Airflow DAG
    ├── dbt seed
    ├── dbt run
    ├── dbt test  ──── FAIL ──→ Slack alert + pipeline stoppé
    └── publish rapport réglementaire
```

---

## Lancer le projet

```bash
# Cloner et setup
git clone https://github.com/tmaddi/finreg_lcr
cd finreg_lcr
uv venv .venv && source .venv/bin/activate
uv pip install dbt-core dbt-snowflake

# Configurer la connexion Snowflake
cp profiles.yml.example ~/.dbt/profiles.yml
# → Renseigner account, user, password

# Lancer le pipeline complet
dbt seed
dbt run
dbt test
dbt docs generate && dbt docs serve
```

---

*Tahar MADDI , Freelance Data Engineer · [LinkedIn](https://www.linkedin.com/in/tahar-maddi) · [Malt](https://www.malt.fr/profile/taharmaddi)*