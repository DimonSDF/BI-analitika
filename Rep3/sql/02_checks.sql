\set ON_ERROR_STOP on
\pset pager off

-- Module V verification: required tables, row counts and sanity checks.

SELECT 'team_1_text_clean' AS object, count(*) AS rows FROM team_1.team_1_text_clean
UNION ALL SELECT 'team_1_text_terms', count(*) FROM team_1.team_1_text_terms
UNION ALL SELECT 'team_1_text_topics', count(*) FROM team_1.team_1_text_topics
UNION ALL SELECT 'team_1_text_sentiment_agg', count(*) FROM team_1.team_1_text_sentiment_agg
UNION ALL SELECT 'team_1_text_kpi_link', count(*) FROM team_1.team_1_text_kpi_link;

-- Every document must have exactly one sentiment label and one topic.
SELECT count(*) AS docs_without_sentiment FROM team_1.team_1_text_clean WHERE sentiment_label IS NULL;
SELECT count(*) AS docs_without_topic FROM team_1.team_1_text_clean WHERE topic_id IS NULL;

-- Dedup check: doc_id is the primary key, so duplicates cannot be inserted.
SELECT count(*) AS duplicate_doc_ids FROM (
    SELECT doc_id FROM team_1.team_1_text_clean GROUP BY doc_id HAVING count(*) > 1
) d;

-- Sentiment vs star rating agreement on rated documents.
SELECT round(100.0 * sum(CASE WHEN sentiment_label = rating_label THEN 1 ELSE 0 END)
             / count(*), 1) AS agreement_pct
FROM team_1.team_1_text_clean
WHERE has_text AND rating_label <> 'unknown';

-- Topic quality: negative share and average rating by cluster.
SELECT topic_id, topic_label, docs, negative_share_pct, avg_rating
FROM team_1.team_1_text_topics ORDER BY topic_id;
