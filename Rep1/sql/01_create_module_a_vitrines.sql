\set ON_ERROR_STOP on
\pset pager off

-- Module A (team_1):
-- 1) Team marts for analytics
-- 2) Incremental refresh function (idempotent upsert)
-- 3) Data Quality (DQ) run log and issue log

CREATE TABLE IF NOT EXISTS team_1.team_1_etl_run_log (
    run_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    run_ts TIMESTAMP NOT NULL DEFAULT now(),
    lookback_days INTEGER NOT NULL,
    from_date DATE NOT NULL,
    to_date DATE NOT NULL,
    source_orders BIGINT NOT NULL DEFAULT 0,
    source_order_items BIGINT NOT NULL DEFAULT 0,
    dq_issues_logged BIGINT NOT NULL DEFAULT 0,
    rows_upserted_sales_daily BIGINT NOT NULL DEFAULT 0,
    rows_upserted_product_sales BIGINT NOT NULL DEFAULT 0,
    notes TEXT
);

CREATE TABLE IF NOT EXISTS team_1.team_1_dq_issues (
    issue_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    issue_ts TIMESTAMP NOT NULL DEFAULT now(),
    run_id BIGINT NOT NULL REFERENCES team_1.team_1_etl_run_log(run_id) ON DELETE CASCADE,
    check_name TEXT NOT NULL,
    severity TEXT NOT NULL CHECK (severity IN ('error', 'warning')),
    failed_rows BIGINT NOT NULL,
    sample TEXT
);

CREATE TABLE IF NOT EXISTS team_1.team_1_sales_daily (
    sales_date DATE PRIMARY KEY,
    orders_cnt INTEGER NOT NULL,
    items_cnt INTEGER NOT NULL,
    unique_customers_cnt INTEGER NOT NULL,
    gross_item_revenue NUMERIC(14, 2) NOT NULL,
    freight_revenue NUMERIC(14, 2) NOT NULL,
    total_revenue NUMERIC(14, 2) NOT NULL,
    avg_order_value NUMERIC(14, 2) NOT NULL,
    payment_total NUMERIC(14, 2) NOT NULL,
    payment_gap NUMERIC(14, 2) NOT NULL,
    updated_at TIMESTAMP NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS team_1.team_1_product_sales (
    sales_date DATE NOT NULL,
    product_id TEXT NOT NULL,
    product_category_name TEXT NOT NULL,
    orders_cnt INTEGER NOT NULL,
    items_cnt INTEGER NOT NULL,
    gross_item_revenue NUMERIC(14, 2) NOT NULL,
    freight_revenue NUMERIC(14, 2) NOT NULL,
    total_revenue NUMERIC(14, 2) NOT NULL,
    updated_at TIMESTAMP NOT NULL DEFAULT now(),
    CONSTRAINT team_1_product_sales_pk PRIMARY KEY (sales_date, product_id)
);

CREATE INDEX IF NOT EXISTS team_1_product_sales_category_idx
    ON team_1.team_1_product_sales (product_category_name);

CREATE OR REPLACE FUNCTION team_1.team_1_refresh_marts(p_lookback_days INTEGER DEFAULT 30)
RETURNS TABLE (
    run_id BIGINT,
    from_date DATE,
    to_date DATE,
    upserted_sales_daily BIGINT,
    upserted_product_sales BIGINT,
    dq_issues BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_min_source_date DATE;
    v_max_source_date DATE;
    v_from_date DATE;
    v_to_date DATE;
    v_run_id BIGINT;
    v_source_orders BIGINT := 0;
    v_source_items BIGINT := 0;
    v_sales_rows BIGINT := 0;
    v_product_rows BIGINT := 0;
    v_dq_issues BIGINT := 0;
BEGIN
    SELECT min(order_purchase_ts::date), max(order_purchase_ts::date)
    INTO v_min_source_date, v_max_source_date
    FROM stg.orders;

    IF v_max_source_date IS NULL THEN
        RAISE NOTICE 'No source data in stg.orders';
        RETURN;
    END IF;

    SELECT GREATEST(
               COALESCE(
                   (SELECT max(sales_date) - p_lookback_days FROM team_1.team_1_sales_daily),
                   v_min_source_date
               ),
               v_min_source_date
           )
    INTO v_from_date;
    v_to_date := v_max_source_date;

    INSERT INTO team_1.team_1_etl_run_log (
        lookback_days,
        from_date,
        to_date,
        notes
    )
    VALUES (
        p_lookback_days,
        v_from_date,
        v_to_date,
        'refresh started'
    )
    RETURNING team_1_etl_run_log.run_id INTO v_run_id;

    DROP TABLE IF EXISTS tmp_orders;
    CREATE TEMP TABLE tmp_orders ON COMMIT DROP AS
    SELECT
        o.order_id,
        o.customer_id,
        o.order_purchase_ts::date AS sales_date,
        o.order_status
    FROM stg.orders o
    WHERE o.order_purchase_ts::date BETWEEN v_from_date AND v_to_date
      AND o.order_status NOT IN ('canceled', 'unavailable');

    SELECT count(*) INTO v_source_orders FROM tmp_orders;

    DROP TABLE IF EXISTS tmp_order_items_dedup;
    CREATE TEMP TABLE tmp_order_items_dedup ON COMMIT DROP AS
    SELECT
        d.order_id,
        d.order_item_id,
        d.product_id,
        d.price::NUMERIC(14, 2) AS price,
        d.freight_value::NUMERIC(14, 2) AS freight_value
    FROM (
        SELECT
            oi.*,
            row_number() OVER (
                PARTITION BY oi.order_id, oi.order_item_id
                ORDER BY oi.price DESC NULLS LAST, oi.freight_value DESC NULLS LAST, oi.product_id
            ) AS rn
        FROM stg.order_items oi
        JOIN tmp_orders o ON o.order_id = oi.order_id
    ) d
    WHERE d.rn = 1
      AND d.price IS NOT NULL
      AND d.freight_value IS NOT NULL
      AND d.price > 0
      AND d.freight_value >= 0;

    SELECT count(*) INTO v_source_items FROM tmp_order_items_dedup;

    DROP TABLE IF EXISTS tmp_payments;
    CREATE TEMP TABLE tmp_payments ON COMMIT DROP AS
    SELECT
        p.order_id,
        round(sum(p.payment_value), 2)::NUMERIC(14, 2) AS payment_total
    FROM stg.payments p
    JOIN tmp_orders o ON o.order_id = p.order_id
    WHERE p.payment_value IS NOT NULL
      AND p.payment_value > 0
    GROUP BY p.order_id;

    DROP TABLE IF EXISTS tmp_order_metrics;
    CREATE TEMP TABLE tmp_order_metrics ON COMMIT DROP AS
    SELECT
        o.sales_date,
        o.order_id,
        o.customer_id,
        count(*)::INTEGER AS items_cnt,
        round(sum(i.price), 2)::NUMERIC(14, 2) AS gross_item_revenue,
        round(sum(i.freight_value), 2)::NUMERIC(14, 2) AS freight_revenue,
        round(sum(i.price + i.freight_value), 2)::NUMERIC(14, 2) AS total_revenue,
        COALESCE(pay.payment_total, 0)::NUMERIC(14, 2) AS payment_total
    FROM tmp_orders o
    JOIN tmp_order_items_dedup i ON i.order_id = o.order_id
    LEFT JOIN tmp_payments pay ON pay.order_id = o.order_id
    GROUP BY
        o.sales_date,
        o.order_id,
        o.customer_id,
        pay.payment_total;

    WITH src AS (
        SELECT
            m.sales_date,
            count(DISTINCT m.order_id)::INTEGER AS orders_cnt,
            sum(m.items_cnt)::INTEGER AS items_cnt,
            count(DISTINCT m.customer_id)::INTEGER AS unique_customers_cnt,
            round(sum(m.gross_item_revenue), 2)::NUMERIC(14, 2) AS gross_item_revenue,
            round(sum(m.freight_revenue), 2)::NUMERIC(14, 2) AS freight_revenue,
            round(sum(m.total_revenue), 2)::NUMERIC(14, 2) AS total_revenue,
            round(avg(m.total_revenue), 2)::NUMERIC(14, 2) AS avg_order_value,
            round(sum(m.payment_total), 2)::NUMERIC(14, 2) AS payment_total,
            round(sum(m.payment_total - m.total_revenue), 2)::NUMERIC(14, 2) AS payment_gap,
            now()::TIMESTAMP AS updated_at
        FROM tmp_order_metrics m
        GROUP BY m.sales_date
    )
    INSERT INTO team_1.team_1_sales_daily (
        sales_date,
        orders_cnt,
        items_cnt,
        unique_customers_cnt,
        gross_item_revenue,
        freight_revenue,
        total_revenue,
        avg_order_value,
        payment_total,
        payment_gap,
        updated_at
    )
    SELECT
        src.sales_date,
        src.orders_cnt,
        src.items_cnt,
        src.unique_customers_cnt,
        src.gross_item_revenue,
        src.freight_revenue,
        src.total_revenue,
        src.avg_order_value,
        src.payment_total,
        src.payment_gap,
        src.updated_at
    FROM src
    ON CONFLICT (sales_date) DO UPDATE
    SET
        orders_cnt = EXCLUDED.orders_cnt,
        items_cnt = EXCLUDED.items_cnt,
        unique_customers_cnt = EXCLUDED.unique_customers_cnt,
        gross_item_revenue = EXCLUDED.gross_item_revenue,
        freight_revenue = EXCLUDED.freight_revenue,
        total_revenue = EXCLUDED.total_revenue,
        avg_order_value = EXCLUDED.avg_order_value,
        payment_total = EXCLUDED.payment_total,
        payment_gap = EXCLUDED.payment_gap,
        updated_at = now();

    GET DIAGNOSTICS v_sales_rows = ROW_COUNT;

    WITH src AS (
        SELECT
            m.sales_date,
            i.product_id,
            COALESCE(p.product_category_name, 'unknown') AS product_category_name,
            count(DISTINCT m.order_id)::INTEGER AS orders_cnt,
            count(*)::INTEGER AS items_cnt,
            round(sum(i.price), 2)::NUMERIC(14, 2) AS gross_item_revenue,
            round(sum(i.freight_value), 2)::NUMERIC(14, 2) AS freight_revenue,
            round(sum(i.price + i.freight_value), 2)::NUMERIC(14, 2) AS total_revenue,
            now()::TIMESTAMP AS updated_at
        FROM tmp_order_metrics m
        JOIN tmp_order_items_dedup i ON i.order_id = m.order_id
        LEFT JOIN stg.products p ON p.product_id = i.product_id
        GROUP BY
            m.sales_date,
            i.product_id,
            COALESCE(p.product_category_name, 'unknown')
    )
    INSERT INTO team_1.team_1_product_sales (
        sales_date,
        product_id,
        product_category_name,
        orders_cnt,
        items_cnt,
        gross_item_revenue,
        freight_revenue,
        total_revenue,
        updated_at
    )
    SELECT
        src.sales_date,
        src.product_id,
        src.product_category_name,
        src.orders_cnt,
        src.items_cnt,
        src.gross_item_revenue,
        src.freight_revenue,
        src.total_revenue,
        src.updated_at
    FROM src
    ON CONFLICT (sales_date, product_id) DO UPDATE
    SET
        product_category_name = EXCLUDED.product_category_name,
        orders_cnt = EXCLUDED.orders_cnt,
        items_cnt = EXCLUDED.items_cnt,
        gross_item_revenue = EXCLUDED.gross_item_revenue,
        freight_revenue = EXCLUDED.freight_revenue,
        total_revenue = EXCLUDED.total_revenue,
        updated_at = now();

    GET DIAGNOSTICS v_product_rows = ROW_COUNT;

    -- DQ check 1: duplicated order-item keys in source for the processed window.
    INSERT INTO team_1.team_1_dq_issues (run_id, check_name, severity, failed_rows, sample)
    SELECT
        v_run_id,
        'duplicate_order_items_key',
        'error',
        count(*),
        format('Window: %s..%s', v_from_date, v_to_date)
    FROM (
        SELECT oi.order_id, oi.order_item_id
        FROM stg.order_items oi
        JOIN tmp_orders o ON o.order_id = oi.order_id
        GROUP BY oi.order_id, oi.order_item_id
        HAVING count(*) > 1
    ) d
    HAVING count(*) > 0;

    -- DQ check 2: invalid item prices removed from marts.
    INSERT INTO team_1.team_1_dq_issues (run_id, check_name, severity, failed_rows, sample)
    SELECT
        v_run_id,
        'invalid_item_price_nonpositive',
        'error',
        count(*),
        'price <= 0 in stg.order_items for current refresh window'
    FROM stg.order_items oi
    JOIN tmp_orders o ON o.order_id = oi.order_id
    WHERE oi.price <= 0
    HAVING count(*) > 0;

    -- DQ check 3: invalid payment values.
    INSERT INTO team_1.team_1_dq_issues (run_id, check_name, severity, failed_rows, sample)
    SELECT
        v_run_id,
        'invalid_payment_value_nonpositive',
        'error',
        count(*),
        'payment_value <= 0 in stg.payments for current refresh window'
    FROM stg.payments p
    JOIN tmp_orders o ON o.order_id = p.order_id
    WHERE p.payment_value <= 0
    HAVING count(*) > 0;

    -- DQ check 4: unknown product category share (warning only).
    INSERT INTO team_1.team_1_dq_issues (run_id, check_name, severity, failed_rows, sample)
    SELECT
        v_run_id,
        'missing_product_category',
        'warning',
        count(*),
        'product_category_name is NULL in stg.products'
    FROM tmp_order_items_dedup i
    LEFT JOIN stg.products p ON p.product_id = i.product_id
    WHERE p.product_category_name IS NULL
    HAVING count(*) > 0;

    -- DQ check 5: large reconciliation gaps (payments vs line totals).
    INSERT INTO team_1.team_1_dq_issues (run_id, check_name, severity, failed_rows, sample)
    SELECT
        v_run_id,
        'payment_reconciliation_gap_gt_1',
        'warning',
        count(*),
        'ABS(payment_total - total_revenue) > 1'
    FROM tmp_order_metrics m
    WHERE abs(m.payment_total - m.total_revenue) > 1
    HAVING count(*) > 0;

    SELECT count(*) INTO v_dq_issues
    FROM team_1.team_1_dq_issues i
    WHERE i.run_id = v_run_id;

    UPDATE team_1.team_1_etl_run_log
    SET
        source_orders = v_source_orders,
        source_order_items = v_source_items,
        dq_issues_logged = v_dq_issues,
        rows_upserted_sales_daily = v_sales_rows,
        rows_upserted_product_sales = v_product_rows,
        notes = 'refresh completed'
    WHERE team_1_etl_run_log.run_id = v_run_id;

    run_id := v_run_id;
    from_date := v_from_date;
    to_date := v_to_date;
    upserted_sales_daily := v_sales_rows;
    upserted_product_sales := v_product_rows;
    dq_issues := v_dq_issues;
    RETURN NEXT;

EXCEPTION
    WHEN OTHERS THEN
        IF v_run_id IS NOT NULL THEN
            UPDATE team_1.team_1_etl_run_log
            SET notes = format('FAILED: %s', SQLERRM)
            WHERE team_1_etl_run_log.run_id = v_run_id;
        END IF;
        RAISE;
END;
$$;

CREATE OR REPLACE VIEW team_1.team_1_dq_summary AS
SELECT
    l.run_id,
    l.run_ts,
    l.from_date,
    l.to_date,
    i.check_name,
    i.severity,
    i.failed_rows,
    i.sample
FROM team_1.team_1_etl_run_log l
LEFT JOIN team_1.team_1_dq_issues i ON i.run_id = l.run_id
ORDER BY l.run_id DESC, i.severity, i.check_name;

-- First load for module A artifacts.
SELECT * FROM team_1.team_1_refresh_marts(30);
