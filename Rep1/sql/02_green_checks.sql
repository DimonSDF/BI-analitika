\set ON_ERROR_STOP on
\pset pager off

\echo '=== GREEN checks: execute incremental refresh ==='
SELECT * FROM team_1.team_1_refresh_marts(30);

\echo ''
\echo '=== Required module A objects ==='
WITH checks AS (
    SELECT 'sales_daily table exists' AS check_name, (to_regclass('team_1.team_1_sales_daily') IS NOT NULL) AS passed
    UNION ALL
    SELECT 'product_sales table exists', (to_regclass('team_1.team_1_product_sales') IS NOT NULL)
    UNION ALL
    SELECT 'dq_issues table exists', (to_regclass('team_1.team_1_dq_issues') IS NOT NULL)
    UNION ALL
    SELECT 'etl_run_log table exists', (to_regclass('team_1.team_1_etl_run_log') IS NOT NULL)
    UNION ALL
    SELECT 'refresh function exists',
           EXISTS (
               SELECT 1
               FROM pg_proc p
               JOIN pg_namespace n ON n.oid = p.pronamespace
               WHERE n.nspname = 'team_1'
                 AND p.proname = 'team_1_refresh_marts'
           )
)
SELECT
    check_name,
    CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS status
FROM checks
ORDER BY check_name;

\echo ''
\echo '=== Mart row counts ==='
SELECT 'team_1_sales_daily' AS mart, count(*) AS rows FROM team_1.team_1_sales_daily
UNION ALL
SELECT 'team_1_product_sales', count(*) FROM team_1.team_1_product_sales
UNION ALL
SELECT 'team_1_dq_issues', count(*) FROM team_1.team_1_dq_issues
UNION ALL
SELECT 'team_1_etl_run_log', count(*) FROM team_1.team_1_etl_run_log
ORDER BY mart;

\echo ''
\echo '=== Uniqueness checks ==='
SELECT
    'sales_daily duplicate dates' AS check_name,
    count(*) AS duplicate_groups
FROM (
    SELECT sales_date
    FROM team_1.team_1_sales_daily
    GROUP BY sales_date
    HAVING count(*) > 1
) t
UNION ALL
SELECT
    'product_sales duplicate keys',
    count(*)
FROM (
    SELECT sales_date, product_id
    FROM team_1.team_1_product_sales
    GROUP BY sales_date, product_id
    HAVING count(*) > 1
) t;

\echo ''
\echo '=== Sample latest daily metrics ==='
SELECT *
FROM team_1.team_1_sales_daily
ORDER BY sales_date DESC
LIMIT 10;

\echo ''
\echo '=== Sample latest DQ checks ==='
SELECT
    run_id,
    check_name,
    severity,
    failed_rows
FROM team_1.team_1_dq_summary
LIMIT 20;
