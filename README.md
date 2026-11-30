# Rep2 — Module B: количественная аналитика и дашборд

Команда: `team_1`  
Инструмент: автономный интерактивный HTML-дашборд на чистом JS/SVG (альтернатива DataLens допустима по заданию).

## Состав

- `dashboard.html` — интерактивный дашборд
- `screenshots/dashboard.png` — общий вид
- `screenshots/dashboard_filtered.png` — пример работы фильтра категории
- `sql/01_create_bi_datasource.sql` — датасорс `team_1.team_1_bi_order_items`
- `data/order_items.csv` — выгрузка датасорса
- `scripts/build_dashboard.py` — пересборка дашборда из PostgreSQL
- `scripts/dashboard_template.html` — шаблон дашборда
- `report/analytics_note.md` — короткая аналитическая записка

## Датасорс

`team_1.team_1_bi_order_items` — одна строка на валидную позицию заказа:

- дата продажи;
- `order_id`, `customer_unique_id`;
- категория товара;
- регион `customer_state`, город `customer_city`;
- выручка `price + freight_value`;
- payment_total.

Очистка повторяет правила модуля A: исключены отменённые/недоступные заказы, дубликаты позиций, неположительные цены и платежи.

## Пересборка

```bash
cd Rep2
python3 scripts/build_dashboard.py
```

Откройте `dashboard.html` в браузере. Никаких внешних библиотек и интернета не требуется.

## Проверено

- 5 визуализаций: динамика выручки, сравнение периодов, топ категорий, структура категорий, топ регионов, заказы по месяцам.
- 3 фильтра: период, категория, регион.
- 5 KPI с индикаторами роста/падения к предыдущему периоду той же длины.
- Фильтрация проверена в браузере: смена категории и сброс корректно пересчитывают показатели.
- Консоль браузера без ошибок.
- Выручка и число заказов за период по умолчанию сверены с `team_1.team_1_sales_daily` из модуля A: 2 910 521.82 и 17 772.

## Публикация

```bash
git init
git add .
git commit -m "Module B: interactive sales dashboard"
git remote add origin <URL_приватного_репозитория_Rep2>
git push -u origin main
```
