\set ON_ERROR_STOP on
\pset pager off

-- Module B datasource for team_1.
-- Grain: one valid order item with date, category, region and revenue.
-- Based on the same cleaning rules as module A marts:
--   * canceled/unavailable orders are excluded;
--   * order_items are deduplicated by (order_id, order_item_id);
--   * price <= 0 and freight_value < 0 are excluded;
--   * invalid payments are excluded from payment_total.

CREATE OR REPLACE VIEW team_1.team_1_bi_order_items AS
WITH valid_orders AS (
    SELECT
        o.order_id,
        o.customer_id,
        o.order_purchase_ts::date AS sales_date
    FROM stg.orders o
    WHERE o.order_status NOT IN ('canceled', 'unavailable')
),
dedup_items AS (
    SELECT
        d.order_id,
        d.product_id,
        d.price::numeric(14, 2) AS price,
        d.freight_value::numeric(14, 2) AS freight_value
    FROM (
        SELECT
            oi.*,
            row_number() OVER (
                PARTITION BY oi.order_id, oi.order_item_id
                ORDER BY oi.price DESC NULLS LAST,
                         oi.freight_value DESC NULLS LAST,
                         oi.product_id
            ) AS rn
        FROM stg.order_items oi
        JOIN valid_orders vo ON vo.order_id = oi.order_id
    ) d
    WHERE d.rn = 1
      AND d.price > 0
      AND d.freight_value >= 0
),
payments AS (
    SELECT
        p.order_id,
        round(sum(p.payment_value), 2)::numeric(14, 2) AS payment_total
    FROM stg.payments p
    WHERE p.payment_value > 0
    GROUP BY p.order_id
)
SELECT
    vo.sales_date,
    vo.order_id,
    COALESCE(c.customer_unique_id, 'unknown') AS customer_unique_id,
    COALESCE(c.customer_state, 'unknown') AS customer_state,
    COALESCE(c.customer_city, 'unknown') AS customer_city,
    COALESCE(p.product_category_name, 'unknown') AS product_category_name,
    i.product_id,
    i.price,
    i.freight_value,
    round(i.price + i.freight_value, 2)::numeric(14, 2) AS revenue,
    COALESCE(pay.payment_total, 0)::numeric(14, 2) AS payment_total
FROM valid_orders vo
JOIN dedup_items i ON i.order_id = vo.order_id
LEFT JOIN stg.customers c ON c.customer_id = vo.customer_id
LEFT JOIN stg.products p ON p.product_id = i.product_id
LEFT JOIN payments pay ON pay.order_id = vo.order_id;

-- Daily KPI view taken from the module A mart to keep dashboard numbers consistent.
CREATE OR REPLACE VIEW team_1.team_1_bi_daily_kpi AS
SELECT
    sales_date,
    orders_cnt,
    unique_customers_cnt,
    total_revenue,
    avg_order_value,
    payment_total,
    payment_gap
FROM team_1.team_1_sales_daily;

SELECT 'team_1_bi_order_items rows' AS object, count(*) AS rows
FROM team_1.team_1_bi_order_items
UNION ALL
SELECT 'team_1_bi_daily_kpi rows', count(*)
FROM team_1.team_1_bi_daily_kpi;
