# Module A - Соответствие критериям оценки

## Подготовка данных (сессия 1)

1. Спроектированы витрины:
   - `team_1.team_1_sales_daily`
   - `team_1.team_1_product_sales`
2. Инкрементальная загрузка:
   - функция `team_1.team_1_refresh_marts(lookback_days)` с `UPSERT`.
3. Базовые проверки качества:
   - таблица `team_1.team_1_dq_issues`, view `team_1.team_1_dq_summary`.
4. Преобразование типов:
   - явные `CAST`/`round(... )::numeric(14,2)` в расчётной функции.
5. Обработка дубликатов:
   - `row_number()` по `(order_id, order_item_id)` и отбор `rn=1`.
6. Оценка погрешности:
   - `payment_gap`, контроль `ABS(payment_total - total_revenue) > 1`.
7. Предобработка программно:
   - вся очистка и агрегация в SQL/PLpgSQL.
8. Отчёт об ошибках:
   - `module_a/reports/module_a_data_quality_report.md`.

## Описание структуры набора данных (сессия 1)

1. Текстовое описание сущностей:
   - `module_a/reports/module_a_dataset_description.md`.
2. Текстовое описание атрибутов:
   - `module_a/reports/module_a_dataset_description.md`.
3. SQL-скрипты витрин:
   - `module_a/sql/01_create_module_a_vitrines.sql`.
4. Схема зависимостей:
   - `module_a/reports/module_a_dependencies.mmd`.

## Подготовка отчетов (сессия 1)

1. Отчёт присутствует:
   - `module_a/reports/module_a_data_quality_report.md`.
2. Предоставлен программный код:
   - `module_a/sql/*.sql`.
3. Код содержит комментарии:
   - комментарии в `module_a/sql/01_create_module_a_vitrines.sql`.
