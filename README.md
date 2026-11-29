# Rep1 — Module A: подготовка витрин и контроль качества данных

Команда: `team_1`  
База: `bi_champ` (PostgreSQL 17, порт `6000`)  
Схема: `team_1` (READ/WRITE)

## Состав решения

- `sql/00_red_checks.sql` — проверки до реализации.
- `sql/01_create_module_a_vitrines.sql` — DDL витрин, DQ-таблиц, журнала запусков, инкрементальной функции.
- `sql/02_green_checks.sql` — проверки после реализации, запуск refresh, контроль уникальности.
- `reports/module_a_data_quality_report.md` — правила качества, найденные отклонения, результаты запусков.
- `reports/module_a_dataset_description.md` — описание сущностей, атрибутов и витрин.
- `reports/module_a_dependencies.mmd` — схема зависимостей витрин.
- `reports/module_a_criteria_mapping.md` — соответствие артефактов критериям модуля A.

## Объекты БД

| Объект | Назначение |
|---|---|
| `team_1.team_1_sales_daily` | Дневная витрина продаж |
| `team_1.team_1_product_sales` | Дневная витрина продаж в разрезе товара |
| `team_1.team_1_refresh_marts(lookback_days)` | Идемпотентный инкрементальный пересчёт витрин |
| `team_1.team_1_dq_issues` | Регистр найденных DQ-отклонений |
| `team_1.team_1_dq_summary` | Сводка DQ-отклонений по запускам |
| `team_1.team_1_etl_run_log` | Журнал запусков ETL |

## Логика инкрементальности

1. Окно пересчёта: от `max(sales_date) - lookback_days` до `max(order_purchase_ts)` в `stg.orders`.
2. `lookback_days = 30` пересчитывает «задние» корректировки.
3. Источниковые дубликаты `stg.order_items` удаляются через `row_number()` по `(order_id, order_item_id)`.
4. Некорректные значения (`price <= 0`, `freight_value < 0`, `payment_value <= 0`) исключаются.
5. Витрины обновляются через `UPSERT` (`ON CONFLICT DO UPDATE`), повторный запуск не создаёт дубликаты.
6. Отменённые и недоступные заказы исключаются из витрин.

## Запуск

```bash
docker exec -e PGPASSWORD='Qw3rty_T1!' -i bi_postgres \
  psql -U team_1 -d bi_champ -f - < sql/00_red_checks.sql

docker exec -e PGPASSWORD='Qw3rty_T1!' -i bi_postgres \
  psql -U team_1 -d bi_champ -f - < sql/01_create_module_a_vitrines.sql

docker exec -e PGPASSWORD='Qw3rty_T1!' -i bi_postgres \
  psql -U team_1 -d bi_champ -f - < sql/02_green_checks.sql
```

Для проверки инкрементальности:

```bash
cd ../bi_tasks
./init_db/start.sh load-batch
docker exec -e PGPASSWORD='Qw3rty_T1!' bi_postgres \
  psql -U team_1 -d bi_champ -c "SELECT * FROM team_1.team_1_refresh_marts(30);"
```

## Результаты валидации

- RED-проверки до реализации: 5/5 FAIL — ожидаемо.
- GREEN-проверки после реализации: 5/5 PASS.
- Загружены все 3 батча, выполнено 4 refresh-запуска.
- `team_1.team_1_sales_daily`: 613 строк, `2016-09-04 … 2018-08-29`.
- `team_1.team_1_product_sales`: 89 228 строк.
- Дубликаты ключей витрин: 0.
- Итоговая выручка: `14,996,223.19`, платежи: `13,506,685.63`, `payment_gap`: `-1,489,537.56`.

## Публикация

Это локальная подготовка репозитория. Для сдачи нужно:

```bash
git init
git add .
git commit -m "Module A: marts, incremental refresh and DQ controls"
git remote add origin <URL_приватного_репозитория_Rep1>
git push -u origin main
```
