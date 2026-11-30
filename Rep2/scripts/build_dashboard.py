#!/usr/bin/env python3
"""Export module B data from PostgreSQL and build a standalone interactive dashboard."""

import csv
import io
import json
import os
import subprocess
from datetime import datetime, timedelta
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DATA_DIR = ROOT / "data"
TEMPLATE = ROOT / "scripts" / "dashboard_template.html"
OUTPUT = ROOT / "dashboard.html"
CSV_OUT = DATA_DIR / "order_items.csv"

SQL = """
COPY (
    SELECT
        sales_date,
        product_category_name,
        customer_state,
        order_id,
        customer_unique_id,
        revenue,
        payment_total
    FROM team_1.team_1_bi_order_items
    ORDER BY sales_date, order_id, product_category_name
) TO STDOUT WITH CSV HEADER
"""


def export_csv() -> str:
    env = os.environ.copy()
    env["PGPASSWORD"] = env.get("PGPASSWORD", "Qw3rty_T1!")
    cmd = [
        "docker", "exec", "-e", f"PGPASSWORD={env['PGPASSWORD']}", "-i",
        "bi_postgres",
        "psql", "-U", "team_1", "-d", "bi_champ", "-P", "pager=off", "-c", SQL,
    ]
    result = subprocess.run(cmd, check=True, capture_output=True, text=True)
    if result.stderr.strip():
        print(result.stderr.strip())
    CSV_OUT.write_text(result.stdout, encoding="utf-8")
    return result.stdout


def build() -> None:
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    csv_text = export_csv()

    reader = csv.DictReader(io.StringIO(csv_text))
    rows = []
    for r in reader:
        rows.append([
            r["sales_date"],
            r["product_category_name"],
            r["customer_state"],
            r["order_id"],
            r["customer_unique_id"],
            round(float(r["revenue"]), 2),
            round(float(r["payment_total"]), 2),
        ])

    dates = [r[0] for r in rows]
    min_date, max_date = min(dates), max(dates)
    default_from = (datetime.strptime(max_date, "%Y-%m-%d") - timedelta(days=89)).strftime("%Y-%m-%d")

    payload = {
        "rows": rows,
        "min_date": min_date,
        "max_date": max_date,
        "row_count": len(rows),
    }

    html = TEMPLATE.read_text(encoding="utf-8")
    html = html.replace("__DATA_JSON__", json.dumps(payload, ensure_ascii=False, separators=(",", ":")))
    html = html.replace("__DEFAULT_FROM__", json.dumps(default_from))
    html = html.replace("__GENERATED_AT__", datetime.now().strftime("%Y-%m-%d %H:%M"))
    OUTPUT.write_text(html, encoding="utf-8")

    print(f"rows: {len(rows):,}")
    print(f"dates: {min_date} .. {max_date}")
    print(f"default window: {default_from} .. {max_date}")
    print(f"csv: {CSV_OUT}")
    print(f"dashboard: {OUTPUT}")


if __name__ == "__main__":
    build()
