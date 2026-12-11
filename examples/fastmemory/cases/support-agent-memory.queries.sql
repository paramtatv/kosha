-- warm-up: the first graph query in a session also loads the graph pages
SELECT * FROM cypher('g', $$ MATCH (a {id: {{F_P_refund_window}}})-[*1..1]->(b) RETURN b $$) AS (v agtype);
-- 1. A refund question: related policies within two hops
SELECT * FROM cypher('g', $$ MATCH (a {id: {{F_P_refund_window}}})-[*1..2]->(b) RETURN b $$) AS (v agtype);
-- 2. Access rule: which of those may a Role_Support agent read? (policy lives in SQL)
SELECT v.sid, v.label FROM fm_edge e JOIN fm_vertex v ON v.vid = e.src WHERE e.dst = {{A_Role_Support}} AND e.rel = 'REQUIRES';
SELECT v.sid, v.label FROM fm_edge e JOIN fm_vertex v ON v.vid = e.src WHERE e.dst = {{A_Role_Finance}} AND e.rel = 'REQUIRES';
-- 3. Policies per role
SELECT e.dst, COUNT(*) FROM fm_edge e WHERE e.rel = 'REQUIRES' GROUP BY e.dst;
-- 4. Path from a cancellation to the data-deletion policy (privacy hand-off)
SELECT * FROM cypher('g', $$ MATCH p = shortestPath((a {id: {{F_P_cancel}}})-[*]->(b {id: {{F_P_data_delete}}})) RETURN p $$) AS (p agtype);
-- 5. Path from a password reset to the takeover policy (security hand-off)
SELECT * FROM cypher('g', $$ MATCH p = shortestPath((a {id: {{F_P_password_reset}}})-[*]->(b {id: {{F_P_account_takeover}}})) RETURN p $$) AS (p agtype);
