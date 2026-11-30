\set ON_ERROR_STOP on
\pset pager off

-- ============================================================================
-- Module D (team_1): витрины управленческой отчётности в схеме team_1.
--
-- Источник: team_1.team_1_bi_order_items (MODULE B). Строка = валидная позиция
-- заказа: отменённые заказы, дубликаты order_item, price <= 0 и freight < 0
-- исключены на уровне модуля B. Заказы считаем COUNT(DISTINCT order_id),
-- клиентов — COUNT(DISTINCT customer_unique_id), выручку — SUM(revenue)
-- (цена + фрахт позиции). payment_total НЕ суммируем: он повторяется на каждую
-- позицию заказа и при суммировании дал бы кратный счёт.
--
-- Важно про исходные данные: первые месяцы лога — тестовые/неполные
-- (2016-09: 2 заказа, 2016-11: нет строк, 2016-12: 1 заказ), а последний
-- месяц 2018-08 и квартал 2018 Q3 неполные. Поэтому в витринах есть флаги
-- is_full_month / is_full_quarter / is_full_year, а YoY/QoQ рассчитываются
-- только для сопоставимых периодов. Это описано в report/module_d_report.md.
-- ============================================================================

-- Порядок удаления: сначала зависимости (VIEW), потом MATERIALIZED VIEW.
DROP VIEW IF EXISTS team_1.team_1_mgmt_kpi_summary;
DROP VIEW IF EXISTS team_1.team_1_mgmt_yearly;
DROP VIEW IF EXISTS team_1.team_1_mgmt_running_totals;
DROP VIEW IF EXISTS team_1.team_1_mgmt_abc_summary;
DROP MATERIALIZED VIEW IF EXISTS team_1.team_1_mgmt_monthly;
DROP MATERIALIZED VIEW IF EXISTS team_1.team_1_mgmt_quarterly;
DROP MATERIALIZED VIEW IF EXISTS team_1.team_1_mgmt_top_categories;
DROP MATERIALIZED VIEW IF EXISTS team_1.team_1_mgmt_top_products;
DROP MATERIALIZED VIEW IF EXISTS team_1.team_1_mgmt_top_customers;
DROP MATERIALIZED VIEW IF EXISTS team_1.team_1_mgmt_cohorts;

-- ----------------------------------------------------------------------------
-- 1. Месячная динамика. Календарный spine заполняет отсутствующие месяцы
--    нулями, иначе лаги "съедают" пропуск и искажают вертикаль.
--    Полный месяц = не раньше 2017-01 и не менее 1000 заказов.
-- ----------------------------------------------------------------------------
CREATE MATERIALIZED VIEW team_1.team_1_mgmt_monthly AS
WITH bounds AS (
    SELECT date_trunc('month', min(sales_date))::date AS min_month,
           date_trunc('month', max(sales_date))::date AS max_month
    FROM team_1.team_1_bi_order_items
),
spine AS (
    SELECT generate_series(min_month, max_month, '1 month'::interval)::date AS month_start
    FROM bounds
),
agg AS (
    SELECT date_trunc('month', sales_date)::date AS month_start,
           count(DISTINCT order_id)::integer AS orders,
           count(DISTINCT customer_unique_id)::integer AS customers,
           count(*)::integer AS items,
           sum(revenue)::numeric(14,2) AS revenue,
           sum(freight_value)::numeric(14,2) AS freight
    FROM team_1.team_1_bi_order_items
    GROUP BY 1
),
base AS (
    SELECT s.month_start,
           coalesce(a.orders, 0)::integer AS orders,
           coalesce(a.customers, 0)::integer AS customers,
           coalesce(a.items, 0)::integer AS items,
           coalesce(a.revenue, 0)::numeric(14,2) AS revenue,
           coalesce(a.freight, 0)::numeric(14,2) AS freight,
           round(coalesce(a.revenue, 0) / nullif(coalesce(a.orders, 0), 0), 2)::numeric(14,2) AS aov,
           (coalesce(a.orders, 0) >= 1000 AND s.month_start >= DATE '2017-01-01') AS is_full_month
    FROM spine s
    LEFT JOIN agg a USING (month_start)
),
lagged AS (
    SELECT *,
           lag(revenue) OVER w AS prev_revenue,
           lag(revenue, 12) OVER w AS yoy_revenue,
           lag(orders, 12) OVER w AS yoy_orders,
           lag(aov, 12) OVER w AS yoy_aov,
           lag(is_full_month, 12) OVER w AS prev_year_full
    FROM base
    WINDOW w AS (ORDER BY month_start)
)
SELECT month_start, orders, customers, items, revenue, freight, aov, is_full_month,
       CASE WHEN prev_revenue > 0
            THEN round(100 * (revenue / prev_revenue - 1), 2) END AS revenue_mom_pct,
       CASE WHEN is_full_month AND prev_year_full AND yoy_revenue > 0
            THEN round(100 * (revenue / yoy_revenue - 1), 2) END AS revenue_yoy_pct,
       CASE WHEN is_full_month AND prev_year_full AND yoy_orders > 0
            THEN round(100 * (orders::numeric / yoy_orders - 1), 2) END AS orders_yoy_pct,
       CASE WHEN is_full_month AND prev_year_full AND yoy_aov > 0
            THEN round(100 * (aov / yoy_aov - 1), 2) END AS aov_yoy_pct,
       (is_full_month AND prev_year_full) AS yoy_comparable
FROM lagged
WITH DATA;

CREATE UNIQUE INDEX team_1_mgmt_monthly_pk ON team_1.team_1_mgmt_monthly (month_start);

-- ----------------------------------------------------------------------------
-- 2. Квартальная динамика: QoQ = lag(1), YoY = lag(4).
--    Полный квартал = 3 календарных месяца с данными и >= 1000 заказов.
-- ----------------------------------------------------------------------------
CREATE MATERIALIZED VIEW team_1.team_1_mgmt_quarterly AS
WITH agg AS (
    SELECT date_trunc('quarter', sales_date)::date AS quarter_start,
           count(DISTINCT order_id)::integer AS orders,
           count(DISTINCT customer_unique_id)::integer AS customers,
           count(DISTINCT date_trunc('month', sales_date)::date)::integer AS active_months,
           sum(revenue)::numeric(14,2) AS revenue
    FROM team_1.team_1_bi_order_items
    GROUP BY 1
),
bounds AS (
    SELECT min(quarter_start) AS min_q, max(quarter_start) AS max_q FROM agg
),
spine AS (
    SELECT generate_series(min_q, max_q, '3 months'::interval)::date AS quarter_start
    FROM bounds
),
base AS (
    SELECT s.quarter_start,
           coalesce(a.orders, 0)::integer AS orders,
           coalesce(a.customers, 0)::integer AS customers,
           coalesce(a.active_months, 0)::integer AS active_months,
           coalesce(a.revenue, 0)::numeric(14,2) AS revenue,
           round(coalesce(a.revenue, 0) / nullif(coalesce(a.orders, 0), 0), 2)::numeric(14,2) AS aov,
           (coalesce(a.active_months, 0) = 3 AND coalesce(a.orders, 0) >= 1000) AS is_full_quarter
    FROM spine s
    LEFT JOIN agg a USING (quarter_start)
),
lagged AS (
    SELECT *,
           lag(revenue) OVER w AS prev_revenue,
           lag(revenue, 4) OVER w AS yoy_revenue,
           lag(is_full_quarter, 4) OVER w AS prev_year_full
    FROM base
    WINDOW w AS (ORDER BY quarter_start)
)
SELECT quarter_start, orders, customers, active_months, revenue, aov, is_full_quarter,
       CASE WHEN prev_revenue > 0
            THEN round(100 * (revenue / prev_revenue - 1), 2) END AS revenue_qoq_pct,
       CASE WHEN is_full_quarter AND prev_year_full AND yoy_revenue > 0
            THEN round(100 * (revenue / yoy_revenue - 1), 2) END AS revenue_yoy_pct,
       (is_full_quarter AND prev_year_full) AS yoy_comparable
FROM lagged
WITH DATA;

CREATE UNIQUE INDEX team_1_mgmt_quarterly_pk ON team_1.team_1_mgmt_quarterly (quarter_start);

-- ----------------------------------------------------------------------------
-- 3. Годовая динамика (VIEW): 2016 и 2018 неполные, поэтому добавляем
--    выручку на активный день и флаг полноты года.
-- ----------------------------------------------------------------------------
CREATE VIEW team_1.team_1_mgmt_yearly AS
WITH y AS (
    SELECT date_trunc('year', sales_date)::date AS year_start,
           count(DISTINCT order_id)::integer AS orders,
           count(DISTINCT customer_unique_id)::integer AS customers,
           count(*)::integer AS items,
           sum(revenue)::numeric(14,2) AS revenue,
           count(DISTINCT sales_date)::integer AS active_days,
           count(DISTINCT date_trunc('month', sales_date)::date)::integer AS active_months
    FROM team_1.team_1_bi_order_items
    GROUP BY 1
),
base AS (
    SELECT *, round(revenue / nullif(orders, 0), 2)::numeric(14,2) AS aov,
           (active_months = 12) AS is_full_year
    FROM y
),
lagged AS (
    SELECT *, lag(revenue) OVER (ORDER BY year_start) AS prev_revenue,
              lag(is_full_year) OVER (ORDER BY year_start) AS prev_full
    FROM base
)
SELECT year_start, orders, customers, items, revenue, aov, active_days, active_months,
       is_full_year,
       round(revenue / nullif(active_days, 0), 2)::numeric(14,2) AS revenue_per_active_day,
       CASE WHEN is_full_year AND prev_full AND prev_revenue > 0
            THEN round(100 * (revenue / prev_revenue - 1), 2) END AS revenue_yoy_pct
FROM lagged;

-- ----------------------------------------------------------------------------
-- 4. Накопительные итоги и скользящее среднее (оконные функции).
-- ----------------------------------------------------------------------------
CREATE VIEW team_1.team_1_mgmt_running_totals AS
SELECT month_start,
       revenue,
       orders,
       sum(revenue) OVER (ORDER BY month_start ROWS UNBOUNDED PRECEDING)::numeric(14,2) AS running_revenue,
       sum(orders) OVER (ORDER BY month_start ROWS UNBOUNDED PRECEDING)::bigint AS running_orders,
       round(avg(revenue) OVER (ORDER BY month_start ROWS BETWEEN 2 PRECEDING AND CURRENT ROW), 2)::numeric(14,2) AS moving_avg_3m,
       row_number() OVER (ORDER BY revenue DESC, month_start) AS revenue_rank,
       round(100 * revenue / sum(revenue) OVER (), 2)::numeric(6,2) AS revenue_share_pct,
       round(100 * sum(revenue) OVER (ORDER BY month_start ROWS UNBOUNDED PRECEDING)
             / sum(revenue) OVER (), 2)::numeric(6,2) AS running_share_pct
FROM team_1.team_1_mgmt_monthly;

-- ----------------------------------------------------------------------------
-- 5. Рейтинг категорий с накопительной долей выручки.
-- ----------------------------------------------------------------------------
CREATE MATERIALIZED VIEW team_1.team_1_mgmt_top_categories AS
WITH agg AS (
    SELECT coalesce(product_category_name, 'unknown') AS category,
           count(DISTINCT order_id)::integer AS orders,
           count(*)::integer AS items,
           count(DISTINCT customer_unique_id)::integer AS customers,
           sum(revenue)::numeric(14,2) AS revenue,
           (coalesce(product_category_name, 'unknown') = 'unknown') AS is_unknown
    FROM team_1.team_1_bi_order_items
    GROUP BY 1
),
r AS (
    SELECT *, sum(revenue) OVER () AS total,
           row_number() OVER (ORDER BY revenue DESC, category) AS revenue_rank
    FROM agg
)
SELECT category, orders, items, customers, revenue,
       round(revenue / nullif(orders, 0), 2)::numeric(14,2) AS aov,
       round(100 * revenue / total, 2)::numeric(6,2) AS revenue_share_pct,
       revenue_rank::integer AS revenue_rank,
       round(100 * sum(revenue) OVER (ORDER BY revenue_rank ROWS UNBOUNDED PRECEDING) / total, 2)::numeric(6,2) AS running_share_pct,
       is_unknown
FROM r
WITH DATA;

CREATE UNIQUE INDEX team_1_mgmt_top_categories_pk ON team_1.team_1_mgmt_top_categories (category);

-- ----------------------------------------------------------------------------
-- 6. Рейтинг товаров + ABC-классификация по правилу Парето:
--    A — первые 70% выручки, B — следующие 20%, C — оставшиеся 10%.
-- ----------------------------------------------------------------------------
CREATE MATERIALIZED VIEW team_1.team_1_mgmt_top_products AS
WITH agg AS (
    SELECT product_id,
           coalesce(product_category_name, 'unknown') AS category,
           count(DISTINCT order_id)::integer AS orders,
           count(*)::integer AS items,
           count(DISTINCT customer_unique_id)::integer AS customers,
           sum(revenue)::numeric(14,2) AS revenue
    FROM team_1.team_1_bi_order_items
    GROUP BY 1, 2
),
r AS (
    SELECT *, sum(revenue) OVER () AS total,
           row_number() OVER (ORDER BY revenue DESC, product_id) AS revenue_rank,
           sum(revenue) OVER (ORDER BY revenue DESC, product_id ROWS UNBOUNDED PRECEDING) AS cum_revenue
    FROM agg
)
SELECT product_id, category, orders, items, customers, revenue,
       round(100 * revenue / total, 4)::numeric(8,4) AS revenue_share_pct,
       revenue_rank::integer AS revenue_rank,
       round(100 * cum_revenue / total, 4)::numeric(8,4) AS running_share_pct,
       CASE WHEN cum_revenue <= 0.70 * total THEN 'A'
            WHEN cum_revenue <= 0.90 * total THEN 'B'
            ELSE 'C' END AS abc_class
FROM r
WITH DATA;

CREATE UNIQUE INDEX team_1_mgmt_top_products_pk ON team_1.team_1_mgmt_top_products (product_id);
CREATE INDEX team_1_mgmt_top_products_abc_idx ON team_1.team_1_mgmt_top_products (abc_class, revenue DESC);

CREATE VIEW team_1.team_1_mgmt_abc_summary AS
SELECT abc_class,
       count(*)::integer AS products,
       sum(revenue)::numeric(14,2) AS revenue,
       round(100 * sum(revenue) / sum(sum(revenue)) OVER (), 2)::numeric(6,2) AS revenue_share_pct,
       round(avg(revenue), 2)::numeric(14,2) AS avg_product_revenue
FROM team_1.team_1_mgmt_top_products
GROUP BY abc_class;

-- ----------------------------------------------------------------------------
-- 7. Рейтинг клиентов (без технического customer_unique_id = 'unknown').
-- ----------------------------------------------------------------------------
CREATE MATERIALIZED VIEW team_1.team_1_mgmt_top_customers AS
WITH agg AS (
    SELECT customer_unique_id,
           max(customer_state) AS state,
           count(DISTINCT order_id)::integer AS orders,
           count(*)::integer AS items,
           sum(revenue)::numeric(14,2) AS revenue
    FROM team_1.team_1_bi_order_items
    WHERE customer_unique_id <> 'unknown'
    GROUP BY 1
),
r AS (
    SELECT *, sum(revenue) OVER () AS total,
           row_number() OVER (ORDER BY revenue DESC, customer_unique_id) AS revenue_rank
    FROM agg
)
SELECT customer_unique_id, state, orders, items, revenue,
       round(revenue / nullif(orders, 0), 2)::numeric(14,2) AS aov,
       revenue_rank::integer AS revenue_rank,
       round(100 * revenue / total, 6)::numeric(10,6) AS revenue_share_pct
FROM r
WITH DATA;

CREATE UNIQUE INDEX team_1_mgmt_top_customers_pk ON team_1.team_1_mgmt_top_customers (customer_unique_id);

-- ----------------------------------------------------------------------------
-- 8. Когорты по месяцу первой покупки. Сетка месяцев 0..23:
--    пустые ячейки показывают 0%, а не выпадают из отчёта.
-- ----------------------------------------------------------------------------
CREATE MATERIALIZED VIEW team_1.team_1_mgmt_cohorts AS
WITH customer_first AS (
    SELECT customer_unique_id,
           date_trunc('month', min(sales_date))::date AS cohort_month
    FROM team_1.team_1_bi_order_items
    WHERE customer_unique_id <> 'unknown'
    GROUP BY 1
),
cohort_size AS (
    SELECT cohort_month, count(*)::integer AS cohort_customers
    FROM customer_first
    GROUP BY 1
),
activity AS (
    SELECT f.cohort_month,
           (extract(year from date_trunc('month', i.sales_date))::integer
            - extract(year from f.cohort_month)::integer) * 12
           + (extract(month from date_trunc('month', i.sales_date))::integer
              - extract(month from f.cohort_month)::integer) AS month_index,
           count(DISTINCT i.customer_unique_id)::integer AS active_customers,
           sum(i.revenue)::numeric(14,2) AS revenue
    FROM team_1.team_1_bi_order_items i
    JOIN customer_first f USING (customer_unique_id)
    GROUP BY 1, 2
),
grid AS (
    SELECT cs.cohort_month,
           gs.month_index::integer AS month_index,
           cs.cohort_customers
    FROM cohort_size cs
    CROSS JOIN generate_series(0, 23) AS gs(month_index)
    WHERE (cs.cohort_month + (gs.month_index || ' months')::interval)::date
          <= (SELECT max(month_start) FROM team_1.team_1_mgmt_monthly)
)
SELECT g.cohort_month,
       g.month_index,
       g.cohort_customers,
       coalesce(a.active_customers, 0)::integer AS active_customers,
       round(100.0 * coalesce(a.active_customers, 0) / nullif(g.cohort_customers, 0), 2)::numeric(6,2) AS retention_pct,
       coalesce(a.revenue, 0)::numeric(14,2) AS revenue,
       round(coalesce(a.revenue, 0) / nullif(coalesce(a.active_customers, 0), 0), 2)::numeric(14,2) AS revenue_per_customer
FROM grid g
LEFT JOIN activity a USING (cohort_month, month_index)
WITH DATA;

CREATE UNIQUE INDEX team_1_mgmt_cohorts_pk ON team_1.team_1_mgmt_cohorts (cohort_month, month_index);

-- ----------------------------------------------------------------------------
-- 9. Сводный KPI-срез для BI: одна строка на текущее состояние витрин.
-- ----------------------------------------------------------------------------
CREATE VIEW team_1.team_1_mgmt_kpi_summary AS
SELECT (SELECT count(*) FROM team_1.team_1_bi_order_items)::bigint AS items,
       (SELECT count(DISTINCT order_id) FROM team_1.team_1_bi_order_items)::bigint AS orders,
       (SELECT count(DISTINCT customer_unique_id) FROM team_1.team_1_bi_order_items
         WHERE customer_unique_id <> 'unknown')::bigint AS customers,
       (SELECT round(sum(revenue), 2) FROM team_1.team_1_bi_order_items) AS revenue,
       (SELECT round(sum(revenue) / count(DISTINCT order_id), 2) FROM team_1.team_1_bi_order_items) AS aov,
       (SELECT round(100.0 * count(*) FILTER (WHERE orders > 1) / count(*), 2)
          FROM (SELECT customer_unique_id, count(DISTINCT order_id) AS orders
                FROM team_1.team_1_bi_order_items
                WHERE customer_unique_id <> 'unknown'
                GROUP BY 1) t) AS repeat_customer_share_pct,
       (SELECT category FROM team_1.team_1_mgmt_top_categories
         WHERE NOT is_unknown ORDER BY revenue DESC LIMIT 1) AS top_category,
       (SELECT min(sales_date) FROM team_1.team_1_bi_order_items) AS first_sale_date,
       (SELECT max(sales_date) FROM team_1.team_1_bi_order_items) AS last_sale_date;

-- ----------------------------------------------------------------------------
-- 10. Единая функция обновления. CONCURRENTLY сохраняет(read) доступ к
--     витринам во время пересчёта; уникальные индексы выше это позволяют.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION team_1.team_1_refresh_management_marts()
RETURNS void
LANGUAGE plpgsql
AS $$
BEGIN
    REFRESH MATERIALIZED VIEW CONCURRENTLY team_1.team_1_mgmt_monthly;
    REFRESH MATERIALIZED VIEW CONCURRENTLY team_1.team_1_mgmt_quarterly;
    REFRESH MATERIALIZED VIEW CONCURRENTLY team_1.team_1_mgmt_top_categories;
    REFRESH MATERIALIZED VIEW CONCURRENTLY team_1.team_1_mgmt_top_products;
    REFRESH MATERIALIZED VIEW CONCURRENTLY team_1.team_1_mgmt_top_customers;
    REFRESH MATERIALIZED VIEW CONCURRENTLY team_1.team_1_mgmt_cohorts;
END;
$$;

COMMENT ON FUNCTION team_1.team_1_refresh_management_marts()
    IS 'Module D: обновление витрин управленческой отчётности без блокировки чтения';

SELECT 'management marts created' AS status,
       (SELECT count(*) FROM team_1.team_1_mgmt_monthly) AS months,
       (SELECT count(*) FROM team_1.team_1_mgmt_quarterly) AS quarters,
       (SELECT count(*) FROM team_1.team_1_mgmt_top_categories) AS categories,
       (SELECT count(*) FROM team_1.team_1_mgmt_top_products) AS products,
       (SELECT count(*) FROM team_1.team_1_mgmt_top_customers) AS customers,
       (SELECT count(*) FROM team_1.team_1_mgmt_cohorts) AS cohort_cells;
