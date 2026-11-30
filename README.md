# Rep4 — Модуль Г: сетевой анализ и рекомендации (team_1)

Три слоя графа на основе витрины заказов модуля Б и тональности отзывов модуля В: категории co-purchase, товар co-purchase и логистические риски «штат → категория».

## Состав

- `sql/01_create_graph_tables.sql` — DDL таблиц `team_1.team_1_graph_*`
- `sql/02_checks.sql` — проверка связности, метрик и рекомендаций
- `scripts/build_module_g.py` — построение графов, метрики, рекомендации, визуализация
- `scripts/graph_template.html` — шаблон интерактивной страницы
- `vendor/networkx-3.7` — локально установленный wheel networkx (без numpy)
- `data/graph_*.csv` — выгрузки узлов, ребер, метрик и рекомендаций
- `dashboard.html` — интерактивная визуализация с тремя вкладками и легендой
- `screenshots/*.png` — три скриншота с подписями в отчёте
- `report/module_g_report.md` — краткий отчёт с интерпретацией и действиями

## Объекты БД

| Таблица | Содержимое |
|---|---|
| `team_1.team_1_graph_nodes` | 166 узлов: degree, weighted degree, betweenness, closeness, PageRank, сообщество |
| `team_1.team_1_graph_edges` | 461 ребро: поддержка, вес, lift, confidence, доля негатива |
| `team_1.team_1_graph_metrics` | 3 строки сводных метрик по слоям |
| `team_1.team_1_graph_recommendations` | 30 рекомендаций: 10 кросс-селл, 20 логистических рисков |

## Запуск

```bash
docker exec -e PGPASSWORD='Qw3rty_T1!' -i bi_postgres \
  psql -U team_1 -d bi_champ -f - < sql/01_create_graph_tables.sql
PYTHONPATH=vendor python3 scripts/build_module_g.py
docker exec -e PGPASSWORD='Qw3rty_T1!' -i bi_postgres \
  psql -U team_1 -d bi_champ -f - < sql/02_checks.sql
```

Откройте `dashboard.html` в браузере: вкладки «Категории», «Товары», «Сеть рисков»; фильтры по степени, весу, сообществу и названию.

## Ключевые цифры

- Категории: 40 узлов, 169 ребер, 1 компонента, модулярность 0.171.
- Товары: 63 узла, 47 ребер, 25 компонент; сеть разрежена из-за однотоварных заказов.
- Логистика: 63 узла, 245 ребер, 1 компонента; хаб — SP (betweenness 0.544).
- Лучший масштабируемый бандл: `cama_mesa_banho` + `casa_conforto` (91 покупка, lift 2.79).
- Главная точка риска: `RJ / informatica_acessorios` — 249 отзывов, 62.2% негатива.
- Проверки: 0 петель, 0 висящих ребер, суммы степеней сходятся.

## Публикация

```bash
git init
git add .
git commit -m "Module G: network analysis and recommendations"
git remote add origin <URL_приватного_репозитория_Rep4>
git push -u origin main
```
