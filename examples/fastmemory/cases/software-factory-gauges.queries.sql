-- warm-up: the first graph query in a session also loads the graph pages
SELECT * FROM cypher('g', $$ MATCH (a {id: {{F_D_escape_0519}}})-[*1..1]->(b) RETURN b $$) AS (v agtype);
-- defect escape -> what it touches within 2 hops
SELECT * FROM cypher('g', $$ MATCH (a {id: {{F_D_escape_0519}}})-[*1..2]->(b) RETURN b $$) AS (v agtype);
-- escape -> the gauge that closes it
SELECT * FROM cypher('g', $$ MATCH p = shortestPath((a {id: {{F_D_escape_0519}}})-[*]->(b {id: {{F_G_currency_round}}})) RETURN p $$) AS (p agtype);
SELECT * FROM cypher('g', $$ MATCH p = shortestPath((a {id: {{F_D_escape_0412}}})-[*]->(b {id: {{F_G_idempotency}}})) RETURN p $$) AS (p agtype);
SELECT * FROM cypher('g', $$ MATCH p = shortestPath((a {id: {{F_D_escape_0603}}})-[*]->(b {id: {{F_G_contract_webhook}}})) RETURN p $$) AS (p agtype);
-- agent change -> the gauge that guards it
SELECT * FROM cypher('g', $$ MATCH p = shortestPath((a {id: {{F_A_agent_refund}}})-[*]->(b {id: {{F_G_idempotency}}})) RETURN p $$) AS (p agtype);
-- Amdahl audit: memory items per role, and the human ones
SELECT e.dst, COUNT(*) FROM fm_edge e WHERE e.rel = 'REQUIRES' GROUP BY e.dst;
SELECT v.sid, v.label FROM fm_edge e JOIN fm_vertex v ON v.vid = e.src WHERE e.dst = {{A_Role_Owner}} AND e.rel = 'REQUIRES';
-- seed by text (toLower CONTAINS -> ILIKE) and prefix lookup (STARTS WITH -> ILIKE 'x%')
SELECT vid, sid, label FROM fm_vertex WHERE sid ILIKE '%webhook%' OR label ILIKE '%webhook%';
SELECT vid, sid FROM fm_vertex WHERE sid ILIKE 'f_g_contract%';
