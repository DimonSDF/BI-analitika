\set ON_ERROR_STOP on
\pset pager off

\echo '=== RED checks: expected FAIL before implementation ==='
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
