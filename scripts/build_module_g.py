#!/usr/bin/env python3
"""Module G: build customer-basket and logistics networks, metrics, recommendations.

Uses the networkx wheel vendored in Rep4/vendor (pure Python, no numpy required).
Data comes from module B order items and module V text sentiment table.
"""

import csv
import io
import json
import math
import os
import random
import subprocess
import sys
from collections import Counter, defaultdict
from datetime import datetime
from itertools import combinations
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "vendor"))
import networkx as nx
from networkx.algorithms.link_analysis.pagerank_alg import _pagerank_python

DATA = ROOT / "data"
TEMPLATE = ROOT / "scripts" / "graph_template.html"
OUTPUT = ROOT / "dashboard.html"
PGPASSWORD = os.environ.get("PGPASSWORD", "Qw3rty_T1!")
TOP_PRODUCTS = 1000      # product nodes: most frequently bought by customers
MIN_PAIR_SUPPORT = 5     # minimum support for category-category edges
MIN_PRODUCT_SUPPORT = 3  # minimum support for product-product edges
MIN_RISK_DOCS = 20       # minimum reviews for a state-category edge

# ---------------------------------------------------------------------------
# Database helpers
# ---------------------------------------------------------------------------

def psql(query: str, input_text: str | None = None) -> str:
    cmd = [
        "docker", "exec", "-e", f"PGPASSWORD={PGPASSWORD}", "-i", "bi_postgres",
        "psql", "-U", "team_1", "-d", "bi_champ", "-P", "pager=off", "-c", query,
    ]
    result = subprocess.run(cmd, input=input_text, capture_output=True, text=True, check=True)
    if result.stderr.strip() and "NOTICE" in result.stderr:
        print(result.stderr.strip())
    return result.stdout

ORDERS_SQL = """
COPY (
    SELECT order_id, product_id, customer_unique_id AS customer_id,
           coalesce(product_category_name, 'unknown') AS category,
           coalesce(customer_state, 'unknown') AS state,
           revenue
    FROM team_1.team_1_bi_order_items
) TO STDOUT WITH CSV HEADER
"""

RISK_SQL = """
COPY (
    SELECT customer_state AS state,
           coalesce(product_category_name, 'unknown') AS category,
           count(*) AS docs,
           sum(CASE WHEN sentiment_label = 'negative' THEN 1 ELSE 0 END) AS neg_docs,
           round(avg(revenue), 2) AS revenue
    FROM team_1.team_1_text_clean
    WHERE has_text AND customer_state IS NOT NULL
    GROUP BY 1, 2
    HAVING count(*) >= 20
) TO STDOUT WITH CSV HEADER
"""

def write_csv(path: Path, header: list[str], rows: list[list]) -> None:
    with path.open("w", encoding="utf-8", newline="") as f:
        w = csv.writer(f)
        w.writerow(header)
        w.writerows(rows)

def copy_in(table: str, columns: list[str], header: list[str], rows: list[list]) -> None:
    buf = io.StringIO()
    w = csv.writer(buf)
    w.writerow(header)
    w.writerows(rows)
    psql(f"COPY team_1.{table} ({', '.join(columns)}) FROM STDIN WITH CSV HEADER", buf.getvalue())

# ---------------------------------------------------------------------------
# Layout: small pure-Python force simulation (networkx layouts need numpy)
# ---------------------------------------------------------------------------

def force_layout(nodes: list[str], edges: list[tuple[str, str]],
                 initial: dict[str, tuple[float, float]] | None = None,
                 iterations: int = 220, seed: int = 7) -> dict[str, tuple[float, float]]:
    rng = random.Random(seed)
    pos = {n: list(initial[n]) if initial and n in initial else
           [rng.uniform(-90, 90), rng.uniform(-90, 90)] for n in nodes}
    k = 34.0
    for step in range(iterations):
        cool = max(0.08, 1.0 - step / iterations)
        for i, a in enumerate(nodes):
            dx = dy = 0.0
            for b in nodes[i + 1:]:
                vx, vy = pos[a][0] - pos[b][0], pos[a][1] - pos[b][1]
                d2 = vx * vx + vy * vy + 0.01
                d = math.sqrt(d2)
                force = k * k / d2
                dx += vx / d * force
                dy += vy / d * force
                pos[b][0] -= vx / d * force * 0.5
                pos[b][1] -= vy / d * force * 0.5
            pos[a][0] += dx * 0.012 * cool
            pos[a][1] += dy * 0.012 * cool
        for a, b in edges:
            vx, vy = pos[b][0] - pos[a][0], pos[b][1] - pos[a][1]
            d = math.sqrt(vx * vx + vy * vy) + 0.01
            force = (d - k) / d * 0.08 * cool
            pos[a][0] += vx * force
            pos[a][1] += vy * force
            pos[b][0] -= vx * force
            pos[b][1] -= vy * force
        cx = sum(p[0] for p in pos.values()) / len(pos)
        cy = sum(p[1] for p in pos.values()) / len(pos)
        for p in pos.values():
            p[0] -= cx * 0.02
            p[1] -= cy * 0.02
    return {n: (round(pos[n][0], 2), round(pos[n][1], 2)) for n in nodes}

# ---------------------------------------------------------------------------
# Graph builders
# ---------------------------------------------------------------------------

def compute_metrics(G: nx.Graph, weight: str) -> dict:
    communities = nx.community.louvain_communities(G, weight=weight, seed=42)
    comm_of = {n: i for i, c in enumerate(communities) for n in c}
    components = sorted(nx.connected_components(G), key=len, reverse=True)
    comp_of = {n: len(c) for c in components for n in c}
    between = nx.betweenness_centrality(G, normalized=True, seed=42)
    close = nx.closeness_centrality(G)
    page = _pagerank_python(G, weight=weight)
    degrees = dict(G.degree())
    weighted = dict(G.degree(weight=weight))
    return {
        "communities": communities, "comm_of": comm_of,
        "components": components, "comp_of": comp_of,
        "between": between, "close": close, "page": page,
        "degree": degrees, "weighted": weighted,
        "modularity": nx.community.modularity(G, communities, weight=weight),
    }

def build_cross_sell(order_rows: list[dict]) -> dict:
    # Categories are the network nodes. Two categories are linked when customers
    # (or one customer across orders) buy both; the Olist data is too sparse at
    # product level for a connected graph, so categories are the right grain.
    category_orders = defaultdict(set)
    category_customers = defaultdict(set)
    category_revenue = defaultdict(float)
    order_categories = defaultdict(set)
    customer_categories = defaultdict(set)
    for r in order_rows:
        cat, cid = r["category"], r["customer_id"] or r["order_id"]
        category_orders[cat].add(r["order_id"])
        category_customers[cat].add(cid)
        category_revenue[cat] += float(r["revenue"])
        order_categories[r["order_id"]].add(cat)
        customer_categories[cid].add(cat)

    order_pairs = Counter()
    customer_pairs = Counter()
    for basket in order_categories.values():
        if len(basket) > 1:
            order_pairs.update(combinations(sorted(basket), 2))
    for basket in customer_categories.values():
        if len(basket) > 1:
            customer_pairs.update(combinations(sorted(basket), 2))
    pair_support = Counter()
    for pair in set(order_pairs) | set(customer_pairs):
        # Same-order evidence and repeat-customer evidence are both counted.
        pair_support[pair] = order_pairs[pair] + customer_pairs[pair]
    total_customers = len(customer_categories)

    G = nx.Graph()
    for (a, b), support in pair_support.items():
        if support >= MIN_PAIR_SUPPORT:
            G.add_edge(a, b, support=support)
    for cat in G.nodes():
        G.nodes[cat].update(
            label=cat, orders=len(category_orders[cat]),
            revenue=round(category_revenue[cat], 2),
        )
    m = compute_metrics(G, "support")

    node_rows = []
    for n in sorted(G.nodes()):
        d = G.nodes[n]
        node_rows.append([
            "K:" + n, "co_purchase", "category", d["label"], m["comm_of"][n],
            m["degree"][n], round(m["weighted"][n], 2), round(m["between"][n], 6),
            round(m["close"][n], 6), round(m["page"][n], 6), m["comp_of"][n],
            None, d["orders"], d["revenue"],
        ])

    edge_rows, recs = [], []
    for a, b, data in G.edges(data=True):
        support = data["support"]
        lift = support * total_customers / (len(category_customers[a]) * len(category_customers[b]))
        confidence = support / min(len(category_customers[a]), len(category_customers[b]))
        G[a][b]["lift"] = round(lift, 4)
        G[a][b]["confidence"] = round(confidence, 4)
        edge_rows.append([
            "K:" + a, "K:" + b, "category_category", support, support,
            round(lift, 4), round(confidence, 4), None, m["comm_of"][a],
        ])
        if support >= 20 and lift > 1.1:
            # Priority = reach x association strength; pure lift would promote
            # one-off niche items over genuinely popular bundles.
            priority = support * math.log1p(lift)
            recs.append([
                f"bundle_{a}_{b}", "cross_sell", a, b, round(priority, 4),
                f"{support} случаев совместной покупки, lift {lift:.2f}, confidence {confidence:.2f}",
                f"Собрать кросс-селл-бандл «{a} + {b}» и протестировать его в рекомендателе.",
            ])
    recs.sort(key=lambda r: -r[4])

    largest = max(len(c) for c in m["components"])
    top_degree = max(m["degree"], key=m["degree"].get)
    top_between = max(m["between"], key=m["between"].get)
    metrics = [[
        "co_purchase", G.number_of_nodes(), G.number_of_edges(), len(m["components"]),
        largest, round(m["modularity"], 4), round(2 * G.number_of_edges() / G.number_of_nodes(), 4),
        round(nx.density(G), 6), G.nodes[top_degree]["label"], G.nodes[top_between]["label"],
    ]]
    return {
        "G": G, "metrics": m, "node_rows": node_rows, "edge_rows": edge_rows,
        "recs": recs, "metrics_rows": metrics, "total_customers": total_customers,
        "pairs_seen": len(pair_support),
    }


def build_product_cobuy(order_rows: list[dict]) -> dict:
    """Product--product projection of the customer--product bipartite graph.

    Two products are connected when enough customers bought both (across all of
    their orders). This is the classic "товар–товар" network used for bundles.
    """
    product_customers = defaultdict(set)
    product_orders = defaultdict(set)
    product_revenue = defaultdict(float)
    product_category = defaultdict(Counter)
    customer_products = defaultdict(set)
    for r in order_rows:
        pid, cid = r["product_id"], r["customer_id"] or r["order_id"]
        product_customers[pid].add(cid)
        product_orders[pid].add(r["order_id"])
        product_revenue[pid] += float(r["revenue"])
        product_category[pid][r["category"]] += 1
        customer_products[cid].add(pid)

    top = {pid for pid, _ in sorted(product_customers.items(),
                                    key=lambda x: -len(x[1]))[:TOP_PRODUCTS]}
    pair_support = Counter()
    for basket in customer_products.values():
        b = sorted(top.intersection(basket))
        if len(b) > 1:
            pair_support.update(combinations(b, 2))
    total_customers = len(customer_products)

    G = nx.Graph()
    for (a, b), support in pair_support.items():
        if support >= MIN_PRODUCT_SUPPORT:
            G.add_edge(a, b, support=support)
    for pid in G.nodes():
        cat = product_category[pid].most_common(1)[0][0]
        G.nodes[pid].update(
            label=f"{cat[:14]} {pid[:6]}", node_type="product",
            orders=len(product_orders[pid]), revenue=round(product_revenue[pid], 2),
        )
    m = compute_metrics(G, "support")

    node_rows = []
    for n in sorted(G.nodes()):
        d = G.nodes[n]
        node_rows.append([
            "P:" + n, "product_cobuy", "product", d["label"], m["comm_of"][n],
            m["degree"][n], round(m["weighted"][n], 2), round(m["between"][n], 6),
            round(m["close"][n], 6), round(m["page"][n], 6), m["comp_of"][n],
            None, d["orders"], d["revenue"],
        ])

    edge_rows, recs = [], []
    for a, b, data in G.edges(data=True):
        support = data["support"]
        lift = support * total_customers / (len(product_customers[a]) * len(product_customers[b]))
        confidence = support / min(len(product_customers[a]), len(product_customers[b]))
        G[a][b]["lift"] = round(lift, 4)
        G[a][b]["confidence"] = round(confidence, 4)
        edge_rows.append([
            "P:" + a, "P:" + b, "product_cobuy", support, support,
            round(lift, 4), round(confidence, 4), None, m["comm_of"][a],
        ])
        if support >= 10 and min(len(product_customers[a]), len(product_customers[b])) >= 10:
            priority = support * math.log1p(lift)
            la, lb = G.nodes[a]["label"], G.nodes[b]["label"]
            recs.append([
                f"bundle_{a[:6]}_{b[:6]}", "cross_sell", la, lb, round(priority, 4),
                f"{support} клиентов купили оба товара, lift {lift:.2f}, confidence {confidence:.2f}",
                f"Добавить бандл «{la} + {lb}» в блок «часто покупают вместе».",
            ])
    recs.sort(key=lambda r: -r[4])

    largest = max(len(c) for c in m["components"])
    top_degree = max(m["degree"], key=m["degree"].get)
    top_between = max(m["between"], key=m["between"].get)
    metrics = [[
        "product_cobuy", G.number_of_nodes(), G.number_of_edges(), len(m["components"]),
        largest, round(m["modularity"], 4), round(2 * G.number_of_edges() / G.number_of_nodes(), 4),
        round(nx.density(G), 6), G.nodes[top_degree]["label"],
        G.nodes[top_between]["label"],
    ]]
    return {
        "G": G, "metrics": m, "node_rows": node_rows, "edge_rows": edge_rows,
        "recs": recs, "metrics_rows": metrics, "total_customers": total_customers,
    }


def build_logistics(risk_rows: list[dict]) -> dict:
    H = nx.Graph()
    state_rev, cat_rev, state_docs, cat_docs = (defaultdict(float) for _ in range(4))
    for r in risk_rows:
        state, cat = "S:" + r["state"], "C:" + r["category"]
        docs, neg, rev = int(r["docs"]), int(r["neg_docs"]), float(r["revenue"])
        share = neg / docs
        H.add_edge(state, cat, docs=docs, neg=neg, negative_share=share, revenue=rev)
        state_rev[state] += rev; cat_rev[cat] += rev
        state_docs[state] += docs; cat_docs[cat] += docs
    for n in H.nodes():
        incident = list(H[n].values())
        docs = sum(e["docs"] for e in incident)
        H.nodes[n].update(
            label=n[2:], node_type="state" if n.startswith("S:") else "category",
            docs=docs, revenue=round(
                state_rev[n] if n.startswith("S:") else cat_rev[n], 2),
            risk=sum(e["neg"] for e in incident) / docs,
        )
    m = compute_metrics(H, "docs")

    node_rows = []
    for n in sorted(H.nodes()):
        d = H.nodes[n]
        node_rows.append([
            n, "logistics", d["node_type"], d["label"], m["comm_of"][n],
            m["degree"][n], round(m["weighted"][n], 2), round(m["between"][n], 6),
            round(m["close"][n], 6), round(m["page"][n], 6), m["comp_of"][n],
            round(d["risk"], 4), d["docs"], d["revenue"],
        ])
    edge_rows, recs = [], []
    for a, b, data in H.edges(data=True):
        edge_rows.append([
            a, b, "state_category", data["docs"], data["docs"], None, None,
            round(data["negative_share"], 4), m["comm_of"][a],
        ])
        state, cat = (a, b) if a.startswith("S:") else (b, a)
        edge_rows[-1][0], edge_rows[-1][1] = state, cat
        if (data["negative_share"] >= 0.45 and data["docs"] >= 50
                and state[2:] != "unknown" and cat[2:] != "unknown"):
            risk_points = data["docs"] * data["negative_share"]
            recs.append([
                f"risk_{state[2:]}_{cat[2:]}", "logistics_risk", state[2:], cat[2:],
                round(risk_points, 4),
                f"{data['docs']} отзывов, негатив {data['negative_share']*100:.1f}%, "
                f"выручка пары {data['revenue']:.0f}",
                f"Проверить SLA и последнюю милю для «{state[2:]} / {cat[2:]}»: "
                "доля негатива выше 45%.",
            ])
    recs.sort(key=lambda r: -r[4])
    largest = max(len(c) for c in m["components"])
    top_degree = max(m["degree"], key=m["degree"].get)
    top_between = max(m["between"], key=m["between"].get)
    metrics = [[
        "logistics", H.number_of_nodes(), H.number_of_edges(), len(m["components"]),
        largest, round(m["modularity"], 4), round(2 * H.number_of_edges() / H.number_of_nodes(), 4),
        round(nx.density(H), 6), H.nodes[top_degree]["label"], H.nodes[top_between]["label"],
    ]]
    return {
        "G": H, "metrics": m, "node_rows": node_rows, "edge_rows": edge_rows,
        "recs": recs, "metrics_rows": metrics,
    }

# ---------------------------------------------------------------------------
# Visualization payload
# ---------------------------------------------------------------------------

def make_payload(*layers: tuple[str, dict]) -> dict:
    payload = {}
    for key, result in layers:
        G, m = result["G"], result["metrics"]
        if len(G) > 180:
            keep = set(sorted(G.nodes(), key=lambda n: -m["degree"][n])[:180])
        else:
            keep = set(G.nodes())
        nodes = [n for n in G.nodes() if n in keep]
        edges = [(a, b) for a, b in G.edges() if a in keep and b in keep]
        if key == "log":
            initial = {}
            states = [n for n in nodes if n.startswith("S:")]
            cats = [n for n in nodes if n.startswith("C:")]
            for i, n in enumerate(states):
                initial[n] = (-90, -70 + 140 * i / max(1, len(states) - 1))
            for i, n in enumerate(cats):
                initial[n] = (90, -90 + 180 * i / max(1, len(cats) - 1))
        else:
            initial = {}
            for c, members in enumerate(m["communities"]):
                angle = 2 * math.pi * c / max(1, len(m["communities"]))
                for i, n in enumerate(sorted(members)):
                    if n in keep:
                        initial[n] = (60 * math.cos(angle) + 8 * (i % 5),
                                      60 * math.sin(angle) + 8 * (i // 5))
        pos = force_layout(nodes, edges, initial)
        node_js = []
        for n in nodes:
            d = G.nodes[n]
            node_js.append({
                "id": n, "label": d["label"], "type": d.get("node_type", ""),
                "community": m["comm_of"][n], "degree": m["degree"][n],
                "between": round(m["between"][n], 4), "page": round(m["page"][n], 4),
                "risk": round(d.get("risk", 0), 4), "orders": d.get("orders", d.get("docs", 0)),
                "x": pos[n][0], "y": pos[n][1],
            })
        edge_js = []
        for a, b in edges:
            data = G[a][b]
            edge_js.append({
                "s": a, "t": b, "w": data.get("support", data.get("docs", 1)),
                "lift": data.get("lift") if key == "cross" else None,
                "risk": round(data.get("negative_share", 0), 3),
            })
        payload[key] = {
            "nodes": node_js, "edges": edge_js,
            "metrics": result["metrics_rows"][0],
            "communities": len(m["communities"]),
            "recs": [{
                "type": r[1], "s": r[2], "o": r[3], "score": float(r[4]),
                "e": r[5], "a": r[6],
            } for r in result["recs"][:10]],
        }
    return payload

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

def main() -> None:
    DATA.mkdir(parents=True, exist_ok=True)
    print("1/7 export order items and text risk data")
    order_rows = list(csv.DictReader(io.StringIO(psql(ORDERS_SQL))))
    risk_rows = list(csv.DictReader(io.StringIO(psql(RISK_SQL))))
    print(f"   order items: {len(order_rows):,}, risk pairs: {len(risk_rows):,}")

    print("2/7 build category co-purchase network")
    cross = build_cross_sell(order_rows)
    print(f"   nodes: {cross['G'].number_of_nodes()}, edges: {cross['G'].number_of_edges()}")

    print("3/7 build product co-purchase network")
    product = build_product_cobuy(order_rows)
    print(f"   nodes: {product['G'].number_of_nodes()}, edges: {product['G'].number_of_edges()}")

    print("4/7 build state-category logistics network")
    log = build_logistics(risk_rows)
    print(f"   nodes: {log['G'].number_of_nodes()}, edges: {log['G'].number_of_edges()}")

    all_nodes = cross["node_rows"] + product["node_rows"] + log["node_rows"]
    all_edges = cross["edge_rows"] + product["edge_rows"] + log["edge_rows"]
    all_metrics = cross["metrics_rows"] + product["metrics_rows"] + log["metrics_rows"]
    all_recs = (cross["recs"][:20] + product["recs"][:20] + log["recs"][:20])
    all_recs.sort(key=lambda r: -r[4])

    print("5/7 write CSV summaries")
    node_header = ["node_id", "layer", "node_type", "label", "community", "degree",
                   "weighted_degree", "betweenness", "closeness", "pagerank",
                   "component_size", "risk_score", "orders", "revenue"]
    edge_header = ["source", "target", "edge_type", "support", "weight", "lift",
                   "confidence", "negative_share", "community"]
    write_csv(DATA / "graph_nodes.csv", node_header, all_nodes)
    write_csv(DATA / "graph_edges.csv", edge_header, all_edges)
    metric_header = ["layer", "nodes", "edges", "components", "largest_component",
                     "modularity", "avg_degree", "density", "top_degree_node",
                     "top_betweenness_node"]
    write_csv(DATA / "graph_metrics.csv", metric_header, all_metrics)
    rec_header = ["rec_id", "rec_type", "subject", "object", "score", "evidence", "action"]
    write_csv(DATA / "graph_recommendations.csv", rec_header, all_recs)

    print("6/7 load results into team_1 tables")
    copy_in("team_1_graph_nodes", node_header, node_header, all_nodes)
    copy_in("team_1_graph_edges", edge_header, edge_header, all_edges)
    copy_in("team_1_graph_metrics", metric_header, metric_header, all_metrics)
    copy_in("team_1_graph_recommendations", rec_header, rec_header, all_recs)

    print("7/7 build interactive visualization")
    payload = make_payload(("cross", cross), ("product", product), ("log", log))
    html = TEMPLATE.read_text(encoding="utf-8")
    html = html.replace("__DATA_JSON__", json.dumps(payload, ensure_ascii=False, separators=(",", ":")))
    html = html.replace("__GENERATED_AT__", datetime.now().strftime("%Y-%m-%d %H:%M"))
    OUTPUT.write_text(html, encoding="utf-8")
    print(f"   dashboard: {OUTPUT}")
    print(f"   done at {datetime.now():%Y-%m-%d %H:%M}")

if __name__ == "__main__":
    main()
