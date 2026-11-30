#!/usr/bin/env python3
"""Module D: выгрузка витрин в CSV и сборка офлайн-отчёта с диаграммами.

Источник — materialized views и view схемы team_1 из sql/01_create_management_marts.sql.
Для подключения используется psql внутри контейнера bi_postgres (psycopg в окружении нет).
"""

import csv
import io
import json
import os
import subprocess
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "data"
TEMPLATE = ROOT / "scripts" / "chart_template.html"
OUTPUT = ROOT / "management_report.html"
PGPASSWORD = os.environ.get("PGPASSWORD")  # пароль передаётся через окружение, в коде секретов нет
if not PGPASSWORD:
    raise SystemExit("Set PGPASSWORD environment variable before running the export")

EXPORTS = {
    "monthly_dynamics.csv": "SELECT * FROM team_1.team_1_mgmt_monthly ORDER BY month_start",
    "quarterly_dynamics.csv": "SELECT * FROM team_1.team_1_mgmt_quarterly ORDER BY quarter_start",
    "yearly_dynamics.csv": "SELECT * FROM team_1.team_1_mgmt_yearly ORDER BY year_start",
    "running_totals.csv": "SELECT * FROM team_1.team_1_mgmt_running_totals ORDER BY month_start",
    "top_categories.csv": "SELECT * FROM team_1.team_1_mgmt_top_categories ORDER BY revenue DESC",
    "top_products.csv": "SELECT * FROM team_1.team_1_mgmt_top_products ORDER BY revenue DESC LIMIT 100",
    "top_customers.csv": "SELECT * FROM team_1.team_1_mgmt_top_customers ORDER BY revenue DESC LIMIT 100",
    "cohorts.csv": "SELECT * FROM team_1.team_1_mgmt_cohorts ORDER BY cohort_month, month_index",
    "abc_summary.csv": "SELECT * FROM team_1.team_1_mgmt_abc_summary ORDER BY abc_class",
    "kpi_summary.csv": "SELECT * FROM team_1.team_1_mgmt_kpi_summary",
}


def psql_copy(sql: str) -> str:
    """COPY query TO STDOUT CSV HEADER through psql inside the DB container."""
    query = f"COPY ({sql}) TO STDOUT WITH CSV HEADER"
    cmd = [
        "docker", "exec", "-e", f"PGPASSWORD={PGPASSWORD}", "-i", "bi_postgres",
        "psql", "-U", "team_1", "-d", "bi_champ", "-P", "pager=off", "-c", query,
    ]
    result = subprocess.run(cmd, capture_output=True, text=True, check=True)
    if result.stderr.strip():
        print(result.stderr.strip())
    return result.stdout


def read_csv(text: str):
    return list(csv.DictReader(io.StringIO(text)))


def num(value, default=0):
    if value in (None, "", "NULL"):
        return default
    return float(value)


def main():
    DATA.mkdir(parents=True, exist_ok=True)
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)

    tables = {}
    print("1/3 export marts to CSV")
    for filename, query in EXPORTS.items():
        text = psql_copy(query)
        (DATA / filename).write_text(text, encoding="utf-8")
        tables[filename] = read_csv(text)
        print(f"   {filename}: {len(tables[filename])} rows")

    monthly = [{**r,
                "revenue": num(r["revenue"]), "orders": int(num(r["orders"])),
                "revenue_mom_pct": num(r["revenue_mom_pct"], None),
                "revenue_yoy_pct": num(r["revenue_yoy_pct"], None),
                "orders_yoy_pct": num(r["orders_yoy_pct"], None),
                "is_full_month": r["is_full_month"] == "t",
                "yoy_comparable": r["yoy_comparable"] == "t"} for r in tables["monthly_dynamics.csv"]]
    quarterly = [{**r,
                  "revenue": num(r["revenue"]), "orders": int(num(r["orders"])),
                  "revenue_qoq_pct": num(r["revenue_qoq_pct"], None),
                  "revenue_yoy_pct": num(r["revenue_yoy_pct"], None),
                  "is_full_quarter": r["is_full_quarter"] == "t"} for r in tables["quarterly_dynamics.csv"]]
    categories = [{**r, "revenue": num(r["revenue"]),
                   "revenue_share_pct": num(r["revenue_share_pct"]),
                   "running_share_pct": num(r["running_share_pct"]),
                   "is_unknown": r["is_unknown"] == "t"}
                  for r in tables["top_categories.csv"] if r["is_unknown"] == "f"]
    customers = [{**r, "revenue": num(r["revenue"]), "orders": int(num(r["orders"])),
                  "items": int(num(r["items"]))} for r in tables["top_customers.csv"]]
    cohorts = [{**r, "cohort_month": r["cohort_month"],
                "month_index": int(num(r["month_index"])),
                "cohort_customers": int(num(r["cohort_customers"])),
                "active_customers": int(num(r["active_customers"])),
                "retention_pct": num(r["retention_pct"])} for r in tables["cohorts.csv"]]
    abc = [{**r, "products": int(num(r["products"])),
            "revenue": num(r["revenue"]),
            "revenue_share_pct": num(r["revenue_share_pct"])} for r in tables["abc_summary.csv"]]
    kpi = {k: num(v) if k not in ("top_category", "first_sale_date", "last_sale_date") else v
           for k, v in tables["kpi_summary.csv"][0].items()}

    retention_1 = [r["retention_pct"] for r in cohorts
                   if r["month_index"] == 1 and r["cohort_customers"] >= 1000]
    avg_retention_1 = sum(retention_1) / len(retention_1) if retention_1 else 0

    payload = {
        "kpi": kpi,
        "monthly": monthly,
        "quarterly": quarterly,
        "categories": categories,
        "customers": customers,
        "cohorts": cohorts,
        "cohort_retention": {1: avg_retention_1},
        "abc": abc,
    }

    print("2/3 render charts page")
    html = TEMPLATE.read_text(encoding="utf-8")
    html = html.replace("__DATA_JSON__", json.dumps(payload, ensure_ascii=False, separators=(",", ":")))
    html = html.replace("__GENERATED_AT__", datetime.now().strftime("%Y-%m-%d %H:%M"))
    OUTPUT.write_text(html, encoding="utf-8")

    print("3/3 done")
    print(f"   report: {OUTPUT}")
    print(f"   revenue: {kpi['revenue']:,.2f} R$ · orders: {kpi['orders']:,.0f} · customers: {kpi['customers']:,.0f}")


if __name__ == "__main__":
    main()
