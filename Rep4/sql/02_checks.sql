\set ON_ERROR_STOP on
\pset pager off

-- Module G verification: structure, graph consistency and metric sanity.

SELECT 'graph_nodes' AS object, count(*) AS rows FROM team_1.team_1_graph_nodes
UNION ALL SELECT 'graph_edges', count(*) FROM team_1.team_1_graph_edges
UNION ALL SELECT 'graph_metrics', count(*) FROM team_1.team_1_graph_metrics
UNION ALL SELECT 'graph_recommendations', count(*) FROM team_1.team_1_graph_recommendations;

SELECT * FROM team_1.team_1_graph_metrics ORDER BY layer;

-- No self-loops, non-positive weights, or dangling endpoints.
SELECT count(*) AS bad_edges FROM team_1.team_1_graph_edges
WHERE source = target OR support <= 0 OR weight <= 0;

SELECT count(*) AS dangling_edges FROM team_1.team_1_graph_edges e
WHERE NOT EXISTS (SELECT 1 FROM team_1.team_1_graph_nodes n WHERE n.node_id = e.source)
   OR NOT EXISTS (SELECT 1 FROM team_1.team_1_graph_nodes n WHERE n.node_id = e.target);

-- Handshaking lemma: sum of degrees = 2 * number of edges for every layer.
SELECT n.layer, sum(n.degree) AS degree_sum,
       2 * (SELECT count(*) FROM team_1.team_1_graph_edges e
            WHERE e.edge_type = CASE n.layer
                WHEN 'co_purchase' THEN 'category_category'
                WHEN 'product_cobuy' THEN 'product_cobuy'
                ELSE 'state_category' END) AS expected_degree_sum
FROM team_1.team_1_graph_nodes n
GROUP BY n.layer ORDER BY n.layer;

-- Every node has centrality metrics and a community label.
SELECT count(*) AS incomplete_nodes FROM team_1.team_1_graph_nodes
WHERE betweenness IS NULL OR closeness IS NULL OR pagerank IS NULL OR community IS NULL;

SELECT rec_type, count(*) AS recommendations
FROM team_1.team_1_graph_recommendations GROUP BY rec_type ORDER BY rec_type;
