# Rep3 — Модуль В: обработка текстовых данных (team_1)

Источник: `raw.text_docs`; обогащение категориями, регионами и выручкой — из витрины модуля Б `team_1.team_1_bi_order_items`. Реализация на чистом Python без внешних библиотек.

## Состав

- `sql/01_create_text_tables.sql` — DDL таблиц `team_1.team_1_text_*`
- `sql/02_checks.sql` — проверка результата
- `scripts/build_module_v.py` — очистка, частоты, TF-IDF + K-means, лексикон тональности, агрегация, загрузка в БД
- `data/*.csv` — сводки по частотам, темам, тональности и KPI
- `report/module_v_report.md` — короткий отчёт с примерами и рекомендациями

## Объекты БД

| Таблица | Содержимое |
|---|---|
| `team_1.team_1_text_clean` | 32 433 очищенных и дедуплицированных документа с тональностью, темой и атрибутами заказа |
| `team_1.team_1_text_terms` | частотный анализ слов |
| `team_1.team_1_text_topics` | 6 кластеров с характерными терминами и метриками |
| `team_1.team_1_text_sentiment_agg` | агрегация по overall / категории / региону / теме × месяц |
| `team_1.team_1_text_kpi_link` | текстовые метрики и KPI по месяцам |

## Запуск

```bash
docker exec -e PGPASSWORD='Qw3rty_T1!' -i bi_postgres \
  psql -U team_1 -d bi_champ -f - < sql/01_create_text_tables.sql
python3 scripts/build_module_v.py
docker exec -e PGPASSWORD='Qw3rty_T1!' -i bi_postgres \
  psql -U team_1 -d bi_champ -f - < sql/02_checks.sql
```

## Ключевые цифры

- 32 607 исходных записей → 32 433 уникальных документа, 32 156 с текстом.
- Тональность: 18 392 positive, 13 652 negative, 112 neutral, 277 no_text.
- Совпадение лексиконной тональности со звёздами: 74.1% на 28 661 оценённом документе.
- 6 тем; самые проблемные — «Заказ не получен» (87.8% негатива) и «Недоставка и задержки» (81.4%).
- Корреляция доли негатива со средним чеком: −0.302.

## Публикация

```bash
git init
git add .
git commit -m "Module V: text cleaning, topics, sentiment and KPI link"
git remote add origin <URL_приватного_репозитория_Rep3>
git push -u origin main
```
