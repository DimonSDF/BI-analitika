\set ON_ERROR_STOP on
\pset pager off

-- Module V: cleaned texts, frequency analysis, topics, sentiment and KPI link.
-- All objects live in the team's own schema; raw/stg/dm stay read-only.

DROP TABLE IF EXISTS team_1.team_1_text_clean CASCADE;
DROP TABLE IF EXISTS team_1.team_1_text_terms CASCADE;
DROP TABLE IF EXISTS team_1.team_1_text_topics CASCADE;
DROP TABLE IF EXISTS team_1.team_1_text_sentiment_agg CASCADE;
DROP TABLE IF EXISTS team_1.team_1_text_kpi_link CASCADE;

-- One row per source document (doc_id is deduplicated).
CREATE TABLE team_1.team_1_text_clean (
    doc_id                text PRIMARY KEY,
    order_id              text,
    review_score          integer,
    rating_label          text,          -- positive / neutral / negative / unknown (rating 0 or 6)
    title_raw             text,
    text_raw              text,
    title_clean           text,
    text_clean            text,          -- original text after whitespace/control cleanup
    text_normalized       text,          -- lowercase, no accents, no punctuation: used for analysis
    has_text              boolean,
    char_count            integer,
    token_count           integer,
    sentiment_label       text,          -- positive / neutral / negative / no_text
    sentiment_score       numeric(9,3),
    sentiment_matches     integer,
    topic_id              integer,
    topic_label           text,
    sales_date            date,
    month                 date,
    product_category_name text,
    customer_state        text,
    revenue               numeric(14,2),
    payment_total         numeric(14,2)
);

CREATE INDEX team_1_text_clean_month_idx ON team_1.team_1_text_clean (month);
CREATE INDEX team_1_text_clean_topic_idx ON team_1.team_1_text_clean (topic_id);
CREATE INDEX team_1_text_clean_sentiment_idx ON team_1.team_1_text_clean (sentiment_label);

-- Unigram frequencies with sentiment context.
CREATE TABLE team_1.team_1_text_terms (
    term              text PRIMARY KEY,
    frequency         integer NOT NULL,
    document_frequency integer NOT NULL,
    positive_docs     integer NOT NULL,
    negative_docs     integer NOT NULL
);

-- K-means topics described by their most characteristic terms.
CREATE TABLE team_1.team_1_text_topics (
    topic_id           integer PRIMARY KEY,
    topic_label        text NOT NULL,
    docs               integer NOT NULL,
    share_pct          numeric(6,2) NOT NULL,
    top_terms          text NOT NULL,
    avg_rating         numeric(5,2),
    negative_share_pct numeric(6,2),
    revenue            numeric(16,2)
);

-- Sentiment aggregated by dimension (overall/category/state/topic) and month.
CREATE TABLE team_1.team_1_text_sentiment_agg (
    dim_type           text NOT NULL,
    dim_value          text NOT NULL,
    month              date NOT NULL,
    docs               integer NOT NULL,
    positive_docs      integer NOT NULL,
    neutral_docs       integer NOT NULL,
    negative_docs      integer NOT NULL,
    negative_share_pct numeric(6,2) NOT NULL,
    avg_sentiment      numeric(7,3) NOT NULL,
    avg_rating         numeric(5,2),
    revenue            numeric(16,2),
    orders             integer NOT NULL,
    PRIMARY KEY (dim_type, dim_value, month)
);

-- Monthly text sentiment linked to quantitative KPIs from module B/A marts.
CREATE TABLE team_1.team_1_text_kpi_link (
    month              date PRIMARY KEY,
    docs               integer NOT NULL,
    negative_docs      integer NOT NULL,
    negative_share_pct numeric(6,2) NOT NULL,
    avg_rating         numeric(5,2),
    revenue            numeric(16,2) NOT NULL,
    orders             integer NOT NULL,
    aov                numeric(14,2) NOT NULL,
    revenue_mom_pct    numeric(8,2),
    neg_share_delta_pp numeric(8,2)
);

SELECT 'module V tables created' AS status;
