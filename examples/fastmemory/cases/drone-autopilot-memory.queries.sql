-- warm-up: the first graph query in a session also loads the graph pages
SELECT * FROM cypher('g', $$ MATCH (a {id: {{F_R_gps_loss}}})-[*1..1]->(b) RETURN b $$) AS (v agtype);
-- 1. GPS lost: which rules and steps share its data within two hops?
SELECT * FROM cypher('g', $$ MATCH (a {id: {{F_R_gps_loss}}})-[*1..2]->(b) RETURN b $$) AS (v agtype);
-- 2. Hard-landing incident: shortest link to the step it changed
SELECT * FROM cypher('g', $$ MATCH p = shortestPath((a {id: {{F_I_hard_landing_0422}}})-[*]->(b {id: {{F_S_preflight}}})) RETURN p $$) AS (p agtype);
SELECT * FROM cypher('g', $$ MATCH p = shortestPath((a {id: {{F_I_hard_landing_0422}}})-[*]->(b {id: {{F_S_landing}}})) RETURN p $$) AS (p agtype);
-- 3. Everything that touches the battery
SELECT * FROM cypher('g', $$ MATCH (a {id: {{D_battery}}})-[*1..1]->(b) RETURN b $$) AS (v agtype);
-- 4. Who may act: rules per role (SQL over the same commit)
SELECT e.dst, COUNT(*) FROM fm_edge e WHERE e.rel = 'REQUIRES' GROUP BY e.dst;
SELECT v.sid, v.label FROM fm_edge e JOIN fm_vertex v ON v.vid = e.src WHERE e.dst = {{A_Role_Pilot}} AND e.rel = 'REQUIRES';
-- 5. Which event fires for the geofence rule
SELECT v.label FROM fm_edge e JOIN fm_vertex v ON v.vid = e.dst WHERE e.src = {{F_R_geofence}} AND e.rel = 'EMITS';
-- 6. PageRank-style centrality is not used here; weighted path for comparison
SELECT * FROM cypher('g', $$ MATCH p = weightedShortestPath((a {id: {{F_R_low_battery}}})-[*]->(b {id: {{F_M_battery_cycles}}})) RETURN p $$) AS (p agtype);
