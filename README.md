# Rep5 — Module D: SQL-аналитика и витрины управленческой отчётности

Команда: `team_1` · База: `bi_champ` (PostgreSQL) · Схема записи: `team_1`.

## Состав

- `sql/01_create_management_marts.sql` — DDL витрин, индексов и функции обновления.
- `sql/02_analytics_queries.sql` — бизнес-вопросы с пояснениями «что считаем / фильтры / допущения».
- `sql/03_checks.sql` — проверки сходимости, ключей, календаря, ABC и когорт (все PASS).
- `scripts/build_module_d.py` — выгрузка витрин в CSV и сборка отчёта с диаграммами.
- `scripts/chart_template.html` — шаблон отчёта.
- `data/*.csv` — выгрузки всех витрин (месяцы, кварталы, годы, накопительные итоги, рейтинги, когорты, ABC, KPI).
- `management_report.html` — интерактивный отчёт с шестью диаграммами, работает офлайн.
- `vendor/chart.umd-4.5.1.js` — вендоренный Chart.js 4.5.1 (MIT, релиз 13.10.2025), см. `vendor/README.md`.
- `screenshots/*.png` — полный отчёт и отдельные диаграммы с подписями в `report/module_d_report.md`.
- `report/module_d_report.md` — краткая записка с выводами, пояснениями к запросам и рекомендациями.

## Объекты БД

| Объект | Тип |
|---|---|
| `team_1.team_1_mgmt_monthly` | MATERIALIZED VIEW |
| `team_1.team_1_mgmt_quarterly` | MATERIALIZED VIEW |
| `team_1.team_1_mgmt_yearly` | VIEW |
| `team_1.team_1_mgmt_running_totals` | VIEW |
| `team_1.team_1_mgmt_top_categories` | MATERIALIZED VIEW |
| `team_1.team_1_mgmt_top_products` | MATERIALIZED VIEW |
| `team_1.team_1_mgmt_top_customers` | MATERIALIZED VIEW |
| `team_1.team_1_mgmt_cohorts` | MATERIALIZED VIEW |
| `team_1.team_1_mgmt_abc_summary` | VIEW |
| `team_1.team_1_mgmt_kpi_summary` | VIEW |
| `team_1.team_1_refresh_management_marts()` | FUNCTION |

## Методика

Источник — `team_1.team_1_bi_order_items` (валидные позиции заказов из модуля Б). Выручка = `price + freight_value`; заказы и клиенты считаются `COUNT(DISTINCT …)`. `payment_total` не суммируется, так как повторяется на каждую позицию заказа. Наличие тестовых месяцев в начале лога и неполного хвоста 2018 года отражено флагами `is_full_month`, `is_full_quarter`, `is_full_year`, `yoy_comparable`: YoY/QoQ показываются только для сопоставимых периодов. Накопительные итоги и рейтинги построены оконными функциями с явным `ROWS`-фреймом; ABC — по правилу 70/20/10; когорты — по месяцу первой покупки с сеткой M0–M23.

## Запуск

```bash
export PGPASSWORD='<пароль команды>'
docker exec -e PGPASSWORD="$PGPASSWORD" -i bi_postgres \
  psql -U team_1 -d bi_champ -f - < sql/01_create_management_marts.sql
docker exec -e PGPASSWORD="$PGPASSWORD" -i bi_postgres \
  psql -U team_1 -d bi_champ -f - < sql/02_analytics_queries.sql
docker exec -e PGPASSWORD="$PGPASSWORD" -i bi_postgres \
  psql -U team_1 -d bi_champ -f - < sql/03_checks.sql
python3 scripts/build_module_d.py
```

Пароль берётся только из переменной окружения `PGPASSWORD`; в SQL-файлах и коде секретов нет. Схемы `raw`, `stg`, `dm` используются только на чтение, все объекты модуля создаются в `team_1`.

## Ключевые цифры

- 14 996 223,19 R$ выручки, 92 887 заказов, 89 996 клиентов, средний чек 161,45 R$.
- 2018-08: 951 607 R$, +49,6% YoY выручки и +48,8% YoY заказов.
- 2018 Q2: +123,9% YoY; пик — ноябрь 2017 (1 120 747 R$).
- Топ-5 категорий — 36,7% выручки; класс A — 5 552 товара (17,5% ассортимента) и 70% выручки.
- Повторные клиенты — 2,88%; удержание M1 — около 0,5%.

## Публикация

Это локальная подготовка репозитория. Для сдачи нужно создать приватный `Rep5` и выполнить `git remote add origin <URL>` + `git push -u origin main`.
