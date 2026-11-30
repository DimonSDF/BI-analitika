\set ON_ERROR_STOP on
\pset pager off

-- ============================================================================
-- Module D (team_1): отвечаем на бизнес-вопросы средствами PostgreSQL.
--
-- Здесь зафиксированы "как считаем" запросы, на которых построены витрины.
-- Общие правила для всех запросов:
--   * источник — team_1.team_1_bi_order_items (валидные позиции заказов);
--   * заказ = COUNT(DISTINCT order_id), клиент = COUNT(DISTINCT customer_unique_id);
--   * выручка = SUM(revenue) = цена + фрахт позиции;
--   * payment_total не суммируем (дублируется на каждую позицию заказа);
--   * 'unknown' в категориях/клиентах оставляем в расчётах, но помечаем;
--   * первые 4 месяца лога и хвост 2018 года неполные — сравнения только
--     для помеченных сопоставимых периодов.
-- ============================================================================

-- Q1. Динамика по месяцам: выручка, заказы, AOV, MoM и YoY.
-- Что считаем: календарная сетка месяцев + агрегаты; лаг 1 = прошлый месяц,
-- лаг 12 = тот же месяц прошлого года. YoY обнуляем для неполных периодов.
-- Фильтры/допущения: полный месяц = >= 1000 заказов с 2017-01; месяц без
-- продаж показываем нулём, чтобы лаг не "перепрыгивал" пропуск.
-- ----------------------------------------------------------------------------
SELECT month_start, orders, revenue, aov,
       revenue_mom_pct, revenue_yoy_pct, orders_yoy_pct, aov_yoy_pct,
       is_full_month, yoy_comparable
FROM team_1.team_1_mgmt_monthly
ORDER BY month_start;

-- Q2. Динамика по кварталам: QoQ = лаг 1 квартал, YoY = лаг 4 квартала.
-- Допущение: 2018 Q3 содержит только июль и август, поэтому помечен
-- is_full_quarter = false и его QoQ (-39%) в выводы не берём.
-- ----------------------------------------------------------------------------
SELECT quarter_start, orders, revenue, aov, active_months,
       revenue_qoq_pct, revenue_yoy_pct, is_full_quarter, yoy_comparable
FROM team_1.team_1_mgmt_quarterly
ORDER BY quarter_start;

-- Q3. Годы: абсолютная выручка и выручка на активный день.
-- Допущение: 2016 (11 дней) и 2018 (8 месяцев) неполные, прямой YoY для
-- 2018 корректно оставить NULL; для сравнения темпа используем последний
-- сопоставимый квартал из Q2 и месячную динамику из Q1.
-- ----------------------------------------------------------------------------
SELECT year_start, orders, customers, revenue, aov,
       active_days, active_months, is_full_year,
       revenue_per_active_day, revenue_yoy_pct
FROM team_1.team_1_mgmt_yearly
ORDER BY year_start;

-- Q4. Накопительные итоги: нарастающая выручка, доля от всей выручки,
-- скользящее среднее за 3 месяца и ранг месяца. Оконные функции с
-- явным ROWS-фреймом, чтобы результат не зависел от tie'ов.
-- ----------------------------------------------------------------------------
SELECT month_start, revenue, running_revenue, moving_avg_3m,
       revenue_rank, revenue_share_pct, running_share_pct
FROM team_1.team_1_mgmt_running_totals
ORDER BY month_start;

-- Q5. Топ-10 категорий (без технической 'unknown') с накопительной долей.
-- Что считаем: выручка, заказы, клиенты, средний чек и вклад в общий объём.
-- Фильтр: is_unknown = false; 'unknown' остаётся в витрине и в сумме 100%.
-- ----------------------------------------------------------------------------
SELECT revenue_rank, category, revenue, orders, customers, aov,
       revenue_share_pct, running_share_pct
FROM team_1.team_1_mgmt_top_categories
WHERE NOT is_unknown
ORDER BY revenue DESC
LIMIT 10;

-- Q6. Топ-10 товаров и их ABC-класс.
-- Допущение: товар идентифицируется по product_id; у товара может быть несколько
-- категорий в источнике — в витрине берём категорию из сгруппированной строки.
-- ----------------------------------------------------------------------------
SELECT revenue_rank, product_id, category, revenue, orders, customers,
       revenue_share_pct, running_share_pct, abc_class
FROM team_1.team_1_mgmt_top_products
ORDER BY revenue DESC
LIMIT 10;

-- Q7. Топ-10 клиентов по выручке.
-- Фильтр: исключаем технический customer_unique_id = 'unknown'.
-- Допущение: клиент считается по стабильному customer_unique_id, а не по
-- customer_id заказа (один человек мог заказывать с разных аккаунтов).
-- ----------------------------------------------------------------------------
SELECT revenue_rank, customer_unique_id, state, revenue, orders, items,
       aov, revenue_share_pct
FROM team_1.team_1_mgmt_top_customers
ORDER BY revenue DESC
LIMIT 10;

-- Q8. Когорты: удержание по месяцу первой покупки.
-- Что считаем: month_index = число месяцев с первой покупки; retention_pct =
-- активные клиенты когорты / размер когорты. Сетка 0..23 с нулями.
-- Фильтр: клиенты с unknown id исключены; будущие месяцы обрезаны по дате
-- последней продажи, чтобы не показывать фиктивные нули.
-- ----------------------------------------------------------------------------
SELECT cohort_month, month_index, cohort_customers, active_customers,
       retention_pct, revenue, revenue_per_customer
FROM team_1.team_1_mgmt_cohorts
ORDER BY cohort_month, month_index;

-- Q9. ABC по товарам: A = первые 70% выручки, B = следующие 20%, C = 10%.
-- Допущение: границы classes проводятся по накопительной сумме выручки
-- в порядке убывания; товары с одинаковой выручкой различаются product_id.
-- ----------------------------------------------------------------------------
SELECT abc_class, products, revenue, revenue_share_pct, avg_product_revenue
FROM team_1.team_1_mgmt_abc_summary
ORDER BY abc_class;

-- Q10. Сводный KPI и обновление витрин.
-- ----------------------------------------------------------------------------
SELECT * FROM team_1.team_1_mgmt_kpi_summary;
SELECT team_1.team_1_refresh_management_marts();
