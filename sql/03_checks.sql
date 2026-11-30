\set ON_ERROR_STOP on
\pset pager off

-- ============================================================================
-- Module D (team_1): контроль витрин управленческой отчётности.
-- Все проверки должны вернуть PASS.
-- ============================================================================

\echo '== objects =='
SELECT c.relname AS object, c.relkind AS kind
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'team_1' AND c.relname LIKE 'team_1_mgmt_%'
ORDER BY c.relname;

\echo '== row counts =='
SELECT 'team_1_mgmt_monthly' AS object, count(*) AS rows FROM team_1.team_1_mgmt_monthly
UNION ALL SELECT 'team_1_mgmt_quarterly', count(*) FROM team_1.team_1_mgmt_quarterly
UNION ALL SELECT 'team_1_mgmt_top_categories', count(*) FROM team_1.team_1_mgmt_top_categories
UNION ALL SELECT 'team_1_mgmt_top_products', count(*) FROM team_1.team_1_mgmt_top_products
UNION ALL SELECT 'team_1_mgmt_top_customers', count(*) FROM team_1.team_1_mgmt_top_customers
UNION ALL SELECT 'team_1_mgmt_cohorts', count(*) FROM team_1.team_1_mgmt_cohorts;

\echo '== revenue reconciliation (marts vs source) =='
WITH src AS (
    SELECT round(sum(revenue), 2) AS v FROM team_1.team_1_bi_order_items
),
checks AS (
    SELECT 'monthly' AS mart, sum(revenue)::numeric(14,2) AS v FROM team_1.team_1_mgmt_monthly
    UNION ALL SELECT 'quarterly', sum(revenue)::numeric(14,2) FROM team_1.team_1_mgmt_quarterly
    UNION ALL SELECT 'categories', sum(revenue)::numeric(14,2) FROM team_1.team_1_mgmt_top_categories
    UNION ALL SELECT 'products', sum(revenue)::numeric(14,2) FROM team_1.team_1_mgmt_top_products
    UNION ALL SELECT 'cohorts_all_months', sum(revenue)::numeric(14,2)
              FROM team_1.team_1_mgmt_cohorts
)
SELECT checks.mart, checks.v, src.v AS source_v,
       CASE WHEN abs(checks.v - src.v) <= 0.01 THEN 'PASS' ELSE 'FAIL' END AS result
FROM checks CROSS JOIN src;

\echo '== duplicate keys =='
SELECT 'monthly' AS object, count(*) AS duplicates FROM (
    SELECT month_start FROM team_1.team_1_mgmt_monthly GROUP BY 1 HAVING count(*) > 1
) d
UNION ALL SELECT 'quarterly', count(*) FROM (
    SELECT quarter_start FROM team_1.team_1_mgmt_quarterly GROUP BY 1 HAVING count(*) > 1
) d
UNION ALL SELECT 'categories', count(*) FROM (
    SELECT category FROM team_1.team_1_mgmt_top_categories GROUP BY 1 HAVING count(*) > 1
) d
UNION ALL SELECT 'products', count(*) FROM (
    SELECT product_id FROM team_1.team_1_mgmt_top_products GROUP BY 1 HAVING count(*) > 1
) d
UNION ALL SELECT 'customers', count(*) FROM (
    SELECT customer_unique_id FROM team_1.team_1_mgmt_top_customers GROUP BY 1 HAVING count(*) > 1
) d
UNION ALL SELECT 'cohorts', count(*) FROM (
    SELECT cohort_month, month_index FROM team_1.team_1_mgmt_cohorts GROUP BY 1,2 HAVING count(*) > 1
) d;

\echo '== calendar continuity =='
SELECT CASE WHEN count(*) FILTER (
                    WHERE nxt IS NOT NULL
                      AND nxt <> (month_start + interval '1 month')::date
               ) = 0 THEN 'PASS' ELSE 'FAIL' END AS monthly_gaps,
       (SELECT count(*) FROM team_1.team_1_mgmt_monthly) AS months
FROM (
    SELECT month_start, lead(month_start) OVER (ORDER BY month_start) AS nxt
    FROM team_1.team_1_mgmt_monthly
) g;

SELECT CASE WHEN count(*) FILTER (
                    WHERE nxt IS NOT NULL
                      AND nxt <> (quarter_start + interval '3 months')::date
               ) = 0 THEN 'PASS' ELSE 'FAIL' END AS quarterly_gaps
FROM (
    SELECT quarter_start, lead(quarter_start) OVER (ORDER BY quarter_start) AS nxt
    FROM team_1.team_1_mgmt_quarterly
) g;

\echo '== window functions and ABC =='
SELECT round(sum(running_revenue), 2) = round((SELECT sum(revenue) FROM team_1.team_1_mgmt_monthly), 2)
       AS running_total_last_ok,
       max(running_share_pct) AS final_running_share_pct
FROM team_1.team_1_mgmt_running_totals
WHERE month_start = (SELECT max(month_start) FROM team_1.team_1_mgmt_monthly);

SELECT abc_class, products, revenue_share_pct,
       CASE WHEN abc_class = 'A' AND revenue_share_pct BETWEEN 69.99 AND 70.01
              OR abc_class = 'B' AND revenue_share_pct BETWEEN 19.99 AND 20.01
              OR abc_class = 'C' AND revenue_share_pct BETWEEN 9.99 AND 10.01
            THEN 'PASS' ELSE 'FAIL' END AS result
FROM team_1.team_1_mgmt_abc_summary ORDER BY abc_class;

\echo '== cohorts validity =='
SELECT CASE WHEN min(retention_pct) >= 0 AND max(retention_pct) <= 100
            AND count(*) FILTER (WHERE month_index = 0 AND retention_pct <> 100) = 0
            THEN 'PASS' ELSE 'FAIL' END AS cohorts_result,
       min(retention_pct) AS min_retention, max(retention_pct) AS max_retention
FROM team_1.team_1_mgmt_cohorts;

\echo '== indexes and refresh function =='
SELECT count(*) AS unique_indexes,
       CASE WHEN count(*) >= 6 THEN 'PASS' ELSE 'FAIL' END AS result
FROM pg_index i
JOIN pg_class c ON c.oid = i.indrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'team_1' AND c.relname LIKE 'team_1_mgmt_%' AND i.indisunique;

SELECT CASE WHEN count(*) = 1 THEN 'PASS' ELSE 'FAIL' END AS refresh_function
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'team_1' AND p.proname = 'team_1_refresh_management_marts';

\echo '== comparable-period flags =='
SELECT count(*) FILTER (WHERE yoy_comparable) AS comparable_months,
       count(*) FILTER (WHERE revenue_yoy_pct IS NOT NULL) AS yoy_values,
       CASE WHEN count(*) FILTER (WHERE yoy_comparable) > 0
                 AND count(*) FILTER (WHERE NOT yoy_comparable AND revenue_yoy_pct IS NOT NULL) = 0
            THEN 'PASS' ELSE 'FAIL' END AS result
FROM team_1.team_1_mgmt_monthly;
