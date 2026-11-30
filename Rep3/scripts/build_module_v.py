#!/usr/bin/env python3
"""Module V: clean texts, frequency/topics/sentiment analysis, KPI link and DB load.

Only the Python standard library is used. Data is exported from PostgreSQL with
psql COPY, processed locally, written to CSV and loaded back into team_1 tables.
"""

import csv
import io
import math
import os
import re
import subprocess
import unicodedata
from collections import Counter, defaultdict
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "data"
PGPASSWORD = os.environ.get("PGPASSWORD", "Qw3rty_T1!")
K = 6  # number of topic clusters

# ---------------------------------------------------------------------------
# Database helpers
# ---------------------------------------------------------------------------

def psql(query: str, input_text: str | None = None) -> str:
    """Run SQL in the bi_postgres container; optionally stream data to COPY FROM STDIN."""
    cmd = [
        "docker", "exec", "-e", f"PGPASSWORD={PGPASSWORD}", "-i", "bi_postgres",
        "psql", "-U", "team_1", "-d", "bi_champ", "-P", "pager=off", "-c", query,
    ]
    result = subprocess.run(
        cmd, input=input_text, capture_output=True, text=True, check=True,
    )
    if result.stderr.strip() and "NOTICE" in result.stderr:
        print(result.stderr.strip())
    return result.stdout


SOURCE_SQL = """
COPY (
    WITH order_agg AS (
        SELECT
            b.order_id,
            sum(b.revenue) AS revenue,
            sum(b.payment_total) AS payment_total,
            min(b.sales_date) AS sales_date,
            (array_agg(b.product_category_name ORDER BY b.revenue DESC))[1] AS product_category_name,
            (array_agg(b.customer_state ORDER BY b.revenue DESC))[1] AS customer_state
        FROM team_1.team_1_bi_order_items b
        GROUP BY b.order_id
    )
    SELECT
        d.doc_id,
        d.order_id,
        d.review_score,
        coalesce(d.doc_title, '') AS doc_title,
        coalesce(d.doc_text, '') AS doc_text,
        d.created_at::date AS created_at,
        a.sales_date,
        coalesce(a.product_category_name, 'unknown') AS product_category_name,
        coalesce(a.customer_state, 'unknown') AS customer_state,
        coalesce(a.revenue, 0) AS revenue,
        coalesce(a.payment_total, 0) AS payment_total
    FROM raw.text_docs d
    LEFT JOIN order_agg a ON a.order_id = d.order_id
    ORDER BY d.doc_id
) TO STDOUT WITH CSV HEADER
"""

# ---------------------------------------------------------------------------
# Text cleaning and tokenisation
# ---------------------------------------------------------------------------

STOPWORDS = set("""
de a o que e do da em um para com uma os no se na por mais as dos como mas ao ele das a seu sua ou
quando muito nos ja eu também so pelo pela ate isso ela entre depois sem mesmo aos seus quem nas me
esse eles você essa numa nem suas meu as minha numa pelos elas qual nos lhe deles essas esses pelas
este dele tu te vocês vos lhes meus minhas teu tua teus tuas nosso nossa nossos nossas dela delas
num umas uns uma uma os as ao aos as as na nas no nos da das do dos de das pelo pelos pela pelas
the and for with that this was are not but have from you your it its to of on in is be at as by
""".split())

# Weighted Portuguese sentiment lexicon (positive > 0, negative < 0).
LEXICON = {
    "otimo": 3, "otima": 3, "excelente": 3, "perfeito": 3, "perfeita": 3,
    "maravilhoso": 3, "maravilhosa": 3, "incrivel": 3, "sensacional": 3,
    "fantastico": 3, "fantastica": 3, "impecavel": 3, "adorei": 3,
    "recomendo": 2, "recomendado": 2, "recomendada": 2, "indico": 2,
    "bom": 2, "boa": 2, "gostei": 2, "gosto": 1, "satisfeito": 2,
    "satisfeita": 2, "rapido": 2, "rapida": 2, "bonito": 2, "bonita": 2,
    "lindo": 2, "linda": 2, "legal": 2, "eficiente": 2, "confiavel": 2,
    "funciona": 2, "otimos": 3, "otimas": 3, "super": 1, "bem": 1,
    "correto": 1, "correta": 1, "util": 1, "qualidade": 1, "antes": 1,
    "feliz": 2, "top": 2, "valeu": 1, "merece": 1, "agradecido": 2,
    "ruim": -3, "pessimo": -3, "pessima": -3, "horrivel": -3,
    "terrivel": -3, "pior": -3, "decepcionado": -3, "decepcionada": -3,
    "decepcao": -3, "defeito": -3, "quebrado": -3, "quebrou": -3,
    "danificado": -3, "descaso": -3, "golpe": -3, "fraude": -3,
    "insatisfeito": -2, "insatisfeita": -2, "atrasado": -2, "atrasada": -2,
    "atraso": -2, "demorou": -2, "demora": -2, "problema": -2,
    "faltou": -2, "faltando": -2, "incompleto": -2, "errado": -2,
    "errada": -2, "enganado": -2, "devolucao": -2, "reembolso": -1,
    "reclamacao": -2, "chateado": -2, "irritado": -2, "sujo": -2,
    "amassado": -2, "impossivel": -2, "nada": -2, "caro": -1,
    "alto": -1, "travando": -1, "trava": -1, "lento": -1, "ruins": -3,
}
NEGATIONS = {"nao", "nunca", "sem", "nem", "tampouco", "jamais"}
INTENSIFIERS = {"muito", "super", "bem", "totalmente", "extremamente", "bastante"}

# Topic vocabulary cleanup: negations and generic e-commerce words carry no topic meaning.
CLUSTER_EXCLUDE = NEGATIONS | INTENSIFIERS | set(
    "produto comprei compra comprar veio foi ainda estou apenas coisa algo recebi "
    "muito bem super tudo esta esse essa tem tinha porque quando sempre agora".split()
)

TOPIC_KEYWORDS = {
    "Доставка и сроки": "entrega entregue chegou chegar prazo atraso atrasado demora demorou correio transportadora enviado envio rapido rapida".split(),
    "Дефекты и комплектность": "defeito quebrado quebrou faltando faltou errado errada cor material acabamento danificado incompleto".split(),
    "Заказ не получен": "chegou prazo compra loja recebi enviado pedido".split(),
    "Цена и стоимость": "preco valor caro barato promocao desconto pago parcela parcelamento custo economia".split(),
    "Продавец и сервис": "vendedor atendimento loja resposta contato ajuda troca devolucao reembolso atencioso".split(),
    "Упаковка": "embalagem caixa pacote intacto amassado lacre embrulho".split(),
    "Рекомендации и удовлетворённость": "recomendo otimo otima excelente gostei adorei satisfeito perfeito sensacional indico qualidade bom bonito".split(),
}

def normalize_text(value: str) -> str:
    """Lowercase, strip accents and punctuation; keep single spaces."""
    text = unicodedata.normalize("NFKD", value.lower())
    text = "".join(ch for ch in text if not unicodedata.combining(ch))
    text = re.sub(r"[^a-z ]+", " ", text)
    return re.sub(r"\s+", " ", text).strip()

def clean_text(value: str) -> str:
    """Remove control characters/URLs and collapse whitespace."""
    text = unicodedata.normalize("NFKC", value or "")
    text = text.replace("\r", " ").replace("\n", " ").replace("\t", " ")
    text = re.sub(r"https?://\S+|www\.\S+|\S+@\S+", " ", text)
    return re.sub(r"\s+", " ", text).strip()

def tokenize(normalized: str) -> list[str]:
    return [t for t in normalized.split() if len(t) >= 2 and t not in STOPWORDS]

# ---------------------------------------------------------------------------
# Sentiment: lexicon + threshold calibration on the 1..5 star rating
# ---------------------------------------------------------------------------

def sentiment_score(tokens: list[str]) -> tuple[float, int]:
    score, hits, neg_window, mult = 0.0, 0, 0, 1.0
    for token in tokens:
        if token in NEGATIONS:
            neg_window = 3
            continue
        if token in INTENSIFIERS:
            mult = 1.5
            continue
        value = LEXICON.get(token)
        if value is not None:
            hits += 1
            value *= mult
            if neg_window:
                value = -value * 0.8
            score += value
        neg_window = max(0, neg_window - 1)
        mult = 1.0
    return round(score, 3), hits

def rating_label(score: int | None) -> str:
    if score is None or score < 1 or score > 5:
        return "unknown"  # 0 and 6 are out-of-scale placeholders in the source
    if score <= 2:
        return "negative"
    if score == 3:
        return "neutral"
    return "positive"

def calibrate(rows: list[dict]) -> tuple[float, float, float]:
    """Choose score thresholds by balanced accuracy against star ratings."""
    samples = [(r["sentiment_score"], r["rating_label"]) for r in rows
               if r["token_count"] and r["rating_label"] != "unknown"]
    best = (-1.0, -1.0, 1.0, 0.0)
    for low in [x / 2 for x in range(-12, 1)]:
        for high in [x / 2 for x in range(0, 13)]:
            if high <= low:
                continue
            hits = Counter()
            total = Counter()
            for score, label in samples:
                pred = "negative" if score <= low else "positive" if score >= high else "neutral"
                total[label] += 1
                if pred == label:
                    hits[label] += 1
            labels = ["negative", "neutral", "positive"]
            balanced = sum(hits[l] / total[l] for l in labels if total[l]) / len(labels)
            accuracy = sum(hits.values()) / max(1, len(samples))
            if balanced > best[0]:
                best = (balanced, low, high, accuracy)
    return best[1], best[2], best[0]

def apply_sentiment(rows: list[dict], low: float, high: float) -> None:
    for r in rows:
        if not r["token_count"]:
            r["sentiment_label"] = "no_text"
            continue
        s = r["sentiment_score"]
        r["sentiment_label"] = "negative" if s <= low else "positive" if s >= high else "neutral"

# ---------------------------------------------------------------------------
# Topic clustering: TF-IDF + cosine K-means (pure Python)
# ---------------------------------------------------------------------------

def build_vectors(rows: list[dict]) -> tuple[list[dict], dict, dict]:
    active = [r for r in rows if r["token_count"] >= 2]
    df = Counter()
    for r in active:
        df.update(set(r["tokens"]))
    vocab = [term for term, n in df.most_common(500)
             if n >= 3 and term not in CLUSTER_EXCLUDE]
    vocab_set = set(vocab)
    n_docs = len(active)
    idf = {t: math.log((n_docs + 1) / (df[t] + 1)) + 1 for t in vocab}
    vectors = []
    for r in active:
        counts = Counter(t for t in r["tokens"] if t in vocab_set)
        vec = {t: (c / len(r["tokens"])) * idf[t] for t, c in counts.items()}
        norm = math.sqrt(sum(v * v for v in vec.values())) or 1.0
        vectors.append({t: v / norm for t, v in vec.items()})
    return vectors, idf, {"active": active, "df": df, "vocab": vocab}

def dot(a: dict, b: dict) -> float:
    if len(a) > len(b):
        a, b = b, a
    return sum(v * b.get(t, 0.0) for t, v in a.items())

def kmeans(vectors: list[dict], k: int = K, iterations: int = 12) -> list[int]:
    # Farthest-first seeding from the longest documents.
    order = sorted(range(len(vectors)), key=lambda i: -len(vectors[i]))
    seeds = [order[0]]
    while len(seeds) < k:
        candidate = max(
            (i for i in order if i not in seeds),
            key=lambda i: min(dot(vectors[i], vectors[s]) for s in seeds),
        )
        seeds.append(candidate)
    centroids = [dict(vectors[s]) for s in seeds]
    assignment = [-1] * len(vectors)
    for _ in range(iterations):
        sums = [defaultdict(float) for _ in range(k)]
        counts = [0] * k
        changed = False
        for i, vec in enumerate(vectors):
            scores = [dot(vec, c) for c in centroids]
            cluster = max(range(k), key=lambda c: scores[c])
            if assignment[i] != cluster:
                changed = True
            assignment[i] = cluster
            counts[cluster] += 1
            for term, value in vec.items():
                sums[cluster][term] += value
        for c in range(k):
            if not counts[c]:
                continue
            vec = {t: v / counts[c] for t, v in sums[c].items()}
            norm = math.sqrt(sum(v * v for v in vec.values())) or 1.0
            centroids[c] = {t: v / norm for t, v in vec.items()}
        if not changed:
            break
    return assignment

def make_topic_labels(rows: list[dict], vectors: list[dict], assignment: list[int]) -> dict:
    # Rank characteristic terms of each cluster by mean TF-IDF weight.
    weights = [defaultdict(float) for _ in range(K)]
    counts = [0] * K
    for vec, cluster in zip(vectors, assignment):
        counts[cluster] += 1
        for term, value in vec.items():
            weights[cluster][term] += value
    used = set()
    labels = {}
    for c in range(K):
        top = [t for t, _ in sorted(weights[c].items(), key=lambda x: -x[1])[:8]
               if t not in CLUSTER_EXCLUDE]
        members = [r for r in rows if r.get("topic_id") == c + 1]
        neg_share = (sum(r["sentiment_label"] == "negative" for r in members) /
                     max(1, len(members)))
        scores = {
            name: sum(weights[c][t] for t in top if t in set(kws))
            for name, kws in TOPIC_KEYWORDS.items()
        }
        name = max(scores, key=scores.get) if max(scores.values()) > 0 else "Прочая тема"
        if name == "Заказ не получен" and neg_share < 0.55:
            name = "Доставка и сроки"
        # Human-readable refinement using the cluster's own vocabulary and tone.
        if any(t in top for t in "loja vendedor atendimento site parabens".split()):
            name = "Продавец и сервис"
        elif any(t in top for t in "qualidade lindo bonita cor material acabamento".split()):
            name = "Качество и внешний вид"
        elif neg_share > 0.72 and any(t in top for t in
                                      "entrega chegou prazo frete correios mercadoria pedido aguardando".split()):
            name = "Недоставка и задержки"
        elif any(t in top for t in "prazo antes entregue dentro combinado conforme".split()):
            name = "Сроки доставки"
        elif neg_share < 0.3:
            name = "Рекомендации и удовлетворённость"
        if name == "Сроки доставки" and "entregue" in top:
            name = "Доставка в срок"
        if name == "Недоставка и задержки" and "pedido" in top:
            name = "Заказ не получен"
        if name in used:
            extra = next((t for t in top if t not in CLUSTER_EXCLUDE), None)
            name = f"{name}: {extra}" if extra else f"{name} ({c + 1})"
        used.add(name)
        labels[c] = (name, top)
    return labels

# ---------------------------------------------------------------------------
# Aggregation and CSV helpers
# ---------------------------------------------------------------------------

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
    query = f"COPY team_1.{table} ({', '.join(columns)}) FROM STDIN WITH CSV HEADER"
    psql(query, buf.getvalue())

def aggregate(rows: list[dict]) -> tuple[list[list], dict]:
    buckets = defaultdict(lambda: {
        "docs": 0, "pos": 0, "neu": 0, "neg": 0, "score": 0.0,
        "rating": 0.0, "rating_n": 0, "revenue": 0.0, "orders": set(),
    })
    for r in rows:
        if not r["token_count"]:
            continue
        month = (r["sales_date"] or r["created_at"])[:7] + "-01"
        dims = [("overall", "ALL"),
                ("category", r["product_category_name"] or "unknown"),
                ("state", r["customer_state"] or "unknown"),
                ("topic", r["topic_label"])]
        for dim_type, dim_value in dims:
            b = buckets[(dim_type, dim_value, month)]
            b["docs"] += 1
            b["pos" if r["sentiment_label"] == "positive" else
              "neg" if r["sentiment_label"] == "negative" else "neu"] += 1
            b["score"] += r["sentiment_score"]
            if r["rating_label"] != "unknown":
                b["rating"] += r["review_score"]
                b["rating_n"] += 1
            b["revenue"] += r["revenue"]
            if r["order_id"]:
                b["orders"].add(r["order_id"])
    out = []
    for (dim_type, dim_value, month), b in sorted(buckets.items()):
        n = b["docs"]
        out.append([
            dim_type, dim_value, month, n, b["pos"], b["neu"], b["neg"],
            round(100 * b["neg"] / n, 2), round(b["score"] / n, 3),
            round(b["rating"] / b["rating_n"], 2) if b["rating_n"] else None,
            round(b["revenue"], 2), len(b["orders"]),
        ])
    return out, buckets

def kpi_link(rows: list[dict], buckets: dict) -> tuple[list[list], dict]:
    # Quantitative KPIs from the module B daily view (consistent with module A).
    raw = psql("""
        COPY (
          SELECT to_char(sales_date, 'YYYY-MM-01') AS month,
                 sum(total_revenue) AS revenue,
                 sum(orders_cnt) AS orders
          FROM team_1.team_1_bi_daily_kpi
          GROUP BY 1 ORDER BY 1
        ) TO STDOUT WITH CSV HEADER
    """)
    kpis = {}
    for r in csv.DictReader(io.StringIO(raw)):
        kpis[r["month"]] = (float(r["revenue"]), int(r["orders"]))

    months = sorted(kpis)
    out, series = [], {}
    for i, month in enumerate(months):
        revenue, orders = kpis[month]
        b = buckets.get(("overall", "ALL", month), {
            "docs": 0, "neg": 0, "rating": 0.0, "rating_n": 0,
        })
        n = max(1, b["docs"])
        neg_share = round(100 * b["neg"] / n, 2)
        prev_revenue = kpis[months[i - 1]][0] if i else None
        prev_b = buckets.get(("overall", "ALL", months[i - 1])) if i else None
        prev_share = round(100 * prev_b["neg"] / max(1, prev_b["docs"]), 2) if prev_b else None
        out.append([
            month, b["docs"], b["neg"], neg_share,
            round(b["rating"] / b["rating_n"], 2) if b["rating_n"] else None,
            round(revenue, 2), orders, round(revenue / orders, 2) if orders else 0,
            round(100 * (revenue - prev_revenue) / prev_revenue, 2) if prev_revenue else None,
            round(neg_share - prev_share, 2) if prev_share is not None else None,
        ])
        series[month] = {
            "neg_share": neg_share,
            "rating": b["rating"] / b["rating_n"] if b["rating_n"] else None,
            "revenue_mom": out[-1][8],
        }
    return out, series

def pearson(pairs: list[tuple[float, float]]) -> float | None:
    if len(pairs) < 3:
        return None
    xs, ys = zip(*pairs)
    mx, my = sum(xs) / len(xs), sum(ys) / len(ys)
    num = sum((x - mx) * (y - my) for x, y in pairs)
    dx = math.sqrt(sum((x - mx) ** 2 for x in xs))
    dy = math.sqrt(sum((y - my) ** 2 for y in ys))
    return round(num / (dx * dy), 3) if dx and dy else None

# ---------------------------------------------------------------------------
# Main pipeline
# ---------------------------------------------------------------------------

def main() -> None:
    DATA.mkdir(parents=True, exist_ok=True)
    print("1/7 export raw texts and order attributes")
    source = psql(SOURCE_SQL)
    raw_rows = list(csv.DictReader(io.StringIO(source)))
    print(f"   source rows: {len(raw_rows):,}")

    print("2/7 clean and deduplicate texts")
    dedup = {}
    for r in raw_rows:
        text = clean_text(r["doc_text"])
        title = clean_text(r["doc_title"])
        key = r["doc_id"]
        candidate = (r, title, text)
        if key not in dedup or len(text) > len(dedup[key][2]):
            dedup[key] = candidate
    rows = []
    for doc_id, (r, title, text) in dedup.items():
        sales_date = r["sales_date"] or r["created_at"] or None
        normalized = normalize_text(text + " " + normalize_text(title))
        tokens = tokenize(normalized)
        score, hits = sentiment_score(tokens)
        rows.append({
            "doc_id": doc_id,
            "order_id": r["order_id"] or None,
            "review_score": int(r["review_score"]),
            "rating_label": rating_label(int(r["review_score"])),
            "title_raw": r["doc_title"],
            "text_raw": r["doc_text"],
            "title_clean": title,
            "text_clean": text,
            "text_normalized": normalized,
            "has_text": bool(tokens),
            "char_count": len(text),
            "token_count": len(tokens),
            "sentiment_score": score,
            "sentiment_matches": hits,
            "tokens": tokens,
            "sales_date": sales_date,
            "month": (sales_date[:7] + "-01") if sales_date else None,
            "product_category_name": r["product_category_name"],
            "customer_state": r["customer_state"],
            "revenue": float(r["revenue"]),
            "payment_total": float(r["payment_total"]),
        })
    print(f"   unique documents: {len(rows):,}, with tokens: {sum(bool(r['token_count']) for r in rows):,}")

    print("3/7 calibrate sentiment and classify tone")
    low, high, balanced = calibrate(rows)
    apply_sentiment(rows, low, high)
    print(f"   thresholds: negative<={low}, neutral<{high}, positive>={high}; balanced accuracy {balanced:.3f}")

    print("4/7 frequency analysis")
    freq = Counter(t for r in rows for t in set(r["tokens"]))
    doc_freq = Counter(t for r in rows for t in set(r["tokens"]))
    pos_docs = Counter(t for r in rows if r["sentiment_label"] == "positive" for t in set(r["tokens"]))
    neg_docs = Counter(t for r in rows if r["sentiment_label"] == "negative" for t in set(r["tokens"]))
    terms = [[t, n, doc_freq[t], pos_docs[t], neg_docs[t]] for t, n in freq.most_common(400)]
    write_csv(DATA / "text_frequencies.csv",
              ["term", "frequency", "document_frequency", "positive_docs", "negative_docs"], terms)

    print("5/7 TF-IDF + K-means topics")
    vectors, idf, meta = build_vectors(rows)
    assignment = kmeans(vectors, K)
    for r, cluster in zip(meta["active"], assignment):
        r["topic_id"] = cluster + 1
    topic_labels = make_topic_labels(rows, vectors, assignment)
    for r in rows:
        r["topic_label"] = topic_labels[r["topic_id"] - 1][0] if r.get("topic_id") else "Без текста"
    for r in rows:
        r.setdefault("topic_id", 0)
        r.setdefault("topic_label", "Без текста")

    print("6/7 aggregate sentiment, topics and KPI link")
    agg, buckets = aggregate(rows)
    kpi_rows, series = kpi_link(rows, buckets)

    topic_rows = []
    for c in range(K):
        label, top = topic_labels[c]
        subset = [r for r in rows if r.get("topic_id") == c + 1]
        n = len(subset)
        rated = [r["review_score"] for r in subset if r["rating_label"] != "unknown"]
        topic_rows.append([
            c + 1, label, n, round(100 * n / len(rows), 2), ", ".join(top),
            round(sum(rated) / len(rated), 2) if rated else None,
            round(100 * sum(r["sentiment_label"] == "negative" for r in subset) / max(1, n), 2),
            round(sum(r["revenue"] for r in subset), 2),
        ])
    write_csv(DATA / "text_topics.csv",
              ["topic_id", "topic_label", "docs", "share_pct", "top_terms",
               "avg_rating", "negative_share_pct", "revenue"], topic_rows)
    write_csv(DATA / "text_sentiment_by_dimension.csv",
              ["dim_type", "dim_value", "month", "docs", "positive_docs",
               "neutral_docs", "negative_docs", "negative_share_pct",
               "avg_sentiment", "avg_rating", "revenue", "orders"], agg)
    write_csv(DATA / "text_kpi_link.csv",
              ["month", "docs", "negative_docs", "negative_share_pct", "avg_rating",
               "revenue", "orders", "aov", "revenue_mom_pct", "neg_share_delta_pp"], kpi_rows)

    sample = sorted((r for r in rows if r["token_count"]),
                    key=lambda r: (-abs(r["sentiment_score"]), -r["char_count"]))[:60]
    write_csv(DATA / "text_clean_sample.csv",
              ["doc_id", "order_id", "review_score", "rating_label", "text_clean",
               "sentiment_label", "sentiment_score", "topic_label", "category", "state"],
              [[r["doc_id"], r["order_id"], r["review_score"], r["rating_label"],
                r["text_clean"], r["sentiment_label"], r["sentiment_score"],
                r["topic_label"], r["product_category_name"], r["customer_state"]] for r in sample])

    print("7/7 load results into team_1 tables")
    copy_in("team_1_text_clean",
            ["doc_id", "order_id", "review_score", "rating_label", "title_raw",
             "text_raw", "title_clean", "text_clean", "text_normalized", "has_text",
             "char_count", "token_count", "sentiment_label", "sentiment_score",
             "sentiment_matches", "topic_id", "topic_label", "sales_date", "month",
             "product_category_name", "customer_state", "revenue", "payment_total"],
            ["doc_id", "order_id", "review_score", "rating_label", "title_raw",
             "text_raw", "title_clean", "text_clean", "text_normalized", "has_text",
             "char_count", "token_count", "sentiment_label", "sentiment_score",
             "sentiment_matches", "topic_id", "topic_label", "sales_date", "month",
             "product_category_name", "customer_state", "revenue", "payment_total"],
            [[r["doc_id"], r["order_id"], r["review_score"], r["rating_label"],
              r["title_raw"], r["text_raw"], r["title_clean"], r["text_clean"],
              r["text_normalized"], r["has_text"], r["char_count"], r["token_count"],
              r["sentiment_label"], r["sentiment_score"], r["sentiment_matches"],
              r.get("topic_id", 0), r.get("topic_label", "Без текста"), r["sales_date"],
              r["month"], r["product_category_name"], r["customer_state"],
              round(r["revenue"], 2), round(r["payment_total"], 2)] for r in rows])

    copy_in("team_1_text_terms",
            ["term", "frequency", "document_frequency", "positive_docs", "negative_docs"],
            ["term", "frequency", "document_frequency", "positive_docs", "negative_docs"], terms)
    copy_in("team_1_text_topics",
            ["topic_id", "topic_label", "docs", "share_pct", "top_terms",
             "avg_rating", "negative_share_pct", "revenue"],
            ["topic_id", "topic_label", "docs", "share_pct", "top_terms",
             "avg_rating", "negative_share_pct", "revenue"], topic_rows)
    copy_in("team_1_text_sentiment_agg",
            ["dim_type", "dim_value", "month", "docs", "positive_docs",
             "neutral_docs", "negative_docs", "negative_share_pct",
             "avg_sentiment", "avg_rating", "revenue", "orders"],
            ["dim_type", "dim_value", "month", "docs", "positive_docs",
             "neutral_docs", "negative_docs", "negative_share_pct",
             "avg_sentiment", "avg_rating", "revenue", "orders"], agg)
    copy_in("team_1_text_kpi_link",
            ["month", "docs", "negative_docs", "negative_share_pct", "avg_rating",
             "revenue", "orders", "aov", "revenue_mom_pct", "neg_share_delta_pp"],
            ["month", "docs", "negative_docs", "negative_share_pct", "avg_rating",
             "revenue", "orders", "aov", "revenue_mom_pct", "neg_share_delta_pp"], kpi_rows)

    stable = [r for r in kpi_rows if r[1] >= 100]  # ignore months with <100 reviews
    print("   correlations (months with >=100 reviews):")
    print(f"     negative_share vs AOV: {pearson([(r[3], r[7]) for r in stable])}")
    print(f"     negative_share vs revenue: {pearson([(r[3], r[5]) for r in stable])}")
    print(f"     avg_rating vs AOV: {pearson([(r[4], r[7]) for r in stable if r[4] is not None])}")
    aligned = [(stable[i][3], stable[i + 1][8]) for i in range(len(stable) - 1)
               if stable[i + 1][8] is not None]
    print(f"     negative_share vs next-month revenue growth: {pearson(aligned)}")
    print(f"   done at {datetime.now():%Y-%m-%d %H:%M}")

if __name__ == "__main__":
    main()
