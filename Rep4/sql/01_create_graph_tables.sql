\set ON_ERROR_STOP on
\pset pager off

-- Module G: network analysis. Two layers share the same node/edge tables:
--   co_purchase : product -- product (customers bought both in one order)
--   logistics   : state -- category (reviews and revenue of that pair)

DROP TABLE IF EXISTS team_1.team_1_graph_nodes CASCADE;
DROP TABLE IF EXISTS team_1.team_1_graph_edges CASCADE;
DROP TABLE IF EXISTS team_1.team_1_graph_metrics CASCADE;
DROP TABLE IF EXISTS team_1.team_1_graph_recommendations CASCADE;

CREATE TABLE team_1.team_1_graph_nodes (
    node_id        text PRIMARY KEY,
    layer          text NOT NULL,      -- co_purchase / logistics
    node_type      text NOT NULL,      -- product / state / category
    label          text NOT NULL,
    community      integer,
    degree         integer NOT NULL,
    weighted_degree numeric(14,2) NOT NULL,
    betweenness    numeric(10,6) NOT NULL,
    closeness      numeric(10,6) NOT NULL,
    pagerank       numeric(10,6) NOT NULL,
    component_size integer NOT NULL,
    risk_score     numeric(7,4),       -- negative review share for logistics nodes
    orders         integer,
    revenue        numeric(16,2)
);

CREATE TABLE team_1.team_1_graph_edges (
    source         text NOT NULL,
    target         text NOT NULL,
    edge_type      text NOT NULL,      -- co_purchase / state_category
    support        integer NOT NULL,
    weight         numeric(14,2) NOT NULL,
    lift           numeric(10,4),
    confidence     numeric(10,4),
    negative_share numeric(7,4),
    community      integer,
    PRIMARY KEY (source, target, edge_type)
);

CREATE TABLE team_1.team_1_graph_metrics (
    layer             text PRIMARY KEY,
    nodes             integer NOT NULL,
    edges             integer NOT NULL,
    components        integer NOT NULL,
    largest_component integer NOT NULL,
    modularity        numeric(8,4) NOT NULL,
    avg_degree        numeric(10,4) NOT NULL,
    density           numeric(10,6) NOT NULL,
    top_degree_node   text NOT NULL,
    top_betweenness_node text NOT NULL
);

CREATE TABLE team_1.team_1_graph_recommendations (
    rec_id      text PRIMARY KEY,
    rec_type    text NOT NULL,         -- cross_sell / logistics_risk
    subject     text NOT NULL,
    object      text NOT NULL,
    score       numeric(10,4) NOT NULL,
    evidence    text NOT NULL,
    action      text NOT NULL
);

CREATE INDEX team_1_graph_nodes_layer_idx ON team_1.team_1_graph_nodes (layer);
CREATE INDEX team_1_graph_edges_layer_idx ON team_1.team_1_graph_edges (edge_type);

SELECT 'module G tables created' AS status;
