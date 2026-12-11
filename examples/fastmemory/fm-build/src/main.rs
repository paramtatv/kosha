//! fm-build: FastMemory graphs for KoshaDB, with no Python.
//!
//!   fm-build graph   <input.atf.md> <output.json> [query ...]
//!       ATF markdown -> FastMemory topology JSON, plus timed SearchMemory queries (median of 200 runs).
//!       ATF sections are read with `ingest::ingest(Format::Atf)` (at FastMemory 8989fa5 `parser::parse_markdown`
//!       reads only entity tags such as `(Function X)`); edges F_ -> D_/A_/E_, then `cluster::run_louvain_inline`.
//!   fm-build sql     <output.json> <load.sql> <ids.json> [--base N] [--graph-rels R1,R2]
//!       Topology JSON -> a psql script that creates fm_vertex / fm_edge rows and writes the graph edges named in
//!       --graph-rels (default CONNECTS_TO) through cypher('g', CREATE ...), both directions. Checks KoshaDB's
//!       512-vertex and 2,048-edge limits first. A summary line goes to stderr.
//!   fm-build resolve <ids.json> <queries.sql>      replace {{F_x}} names with vertex ids (stdout, \timing on first)
//!   fm-build name    <ids.json> <psql output>      replace 4-digit vertex ids with their FastMemory names (stdout)
use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::time::Instant;
use serde_json::Value;

fn die(msg: &str) -> ! {
    eprintln!("fm-build: {msg}");
    std::process::exit(2)
}

fn read(path: &str) -> String {
    std::fs::read_to_string(path).unwrap_or_else(|e| die(&format!("{path}: {e}")))
}

fn write(path: &str, data: &str) {
    std::fs::write(path, data).unwrap_or_else(|e| die(&format!("{path}: {e}")))
}

// ---- graph -------------------------------------------------------------------------------------------------

fn cmd_graph(a: &[String]) {
    if a.len() < 2 { die("usage: fm-build graph <input.atf.md> <output.json> [query ...]") }
    let src = read(&a[0]);
    let t0 = Instant::now();
    let mut np = 0usize;
    let ing = fastmemory::ingest::ingest(&src, fastmemory::ingest::Format::Atf, &a[0], &mut np);
    let atfs = ing.atfs.clone();
    let mut edges = Vec::new();
    for atf in &atfs {
        let f = format!("F_{}", atf.id);
        for d in &atf.data_connections { edges.push((f.clone(), format!("D_{}", d))); }
        for x in atf.access.split(',').map(str::trim).filter(|s| !s.is_empty()) { edges.push((f.clone(), format!("A_{}", x))); }
        for x in atf.events.split(',').map(str::trim).filter(|s| !s.is_empty()) { edges.push((f.clone(), format!("E_{}", x))); }
    }
    let json = fastmemory::cluster::run_louvain_inline(&edges, &atfs);
    let build_us = t0.elapsed().as_micros();
    write(&a[1], &json);
    let blocks: Value = serde_json::from_str(&json).unwrap_or_else(|e| die(&format!("topology JSON: {e}")));
    eprintln!("atfs={} edges={} blocks={} build_us={}", atfs.len(), edges.len(), blocks.as_array().map_or(0, |b| b.len()), build_us);

    let docs: Vec<(String, String)> = atfs.iter().map(|x| (format!("## [ID: {}]\n**Action:** {}\n**Logic:** {}", x.id, x.action, x.logic), x.id.clone())).collect();
    let mem = fastmemory::search::Memory::from_documents(&docs);
    for q in &a[2..] {
        let mut ts = Vec::new();
        let mut r = None;
        for _ in 0..200 { let t = Instant::now(); r = Some(mem.search(q, 3)); ts.push(t.elapsed().as_nanos()); }
        ts.sort();
        let v = serde_json::to_value(&r.unwrap()).unwrap_or_default();
        let top: Vec<String> = v["hits"].as_array().map(|h| h.iter().take(3).map(|x| x["id"].as_str().unwrap_or("").to_string()).collect()).unwrap_or_default();
        println!("{}\tmedian_us={:.1}\tstage={}\ttop={:?}\tcorrections={}", q, ts[ts.len() / 2] as f64 / 1000.0, v["stage"], top, v["corrections"]);
    }
}

// ---- sql ---------------------------------------------------------------------------------------------------

struct Vert { kind: String, label: String, meta: Vec<(&'static str, Value)>, block: Option<String> }

/// JSON text for a value, ASCII only (non-ASCII as \uXXXX), with ", " and ": " separators.
fn ascii_json(v: &Value) -> String {
    match v {
        Value::String(s) => {
            let mut o = String::from("\"");
            for c in s.chars() {
                match c {
                    '"' => o.push_str("\\\""),
                    '\\' => o.push_str("\\\\"),
                    '\n' => o.push_str("\\n"),
                    '\r' => o.push_str("\\r"),
                    '\t' => o.push_str("\\t"),
                    c if (c as u32) < 0x20 || (c as u32) > 0x7e => {
                        let mut buf = [0u16; 2];
                        for u in c.encode_utf16(&mut buf) { o.push_str(&format!("\\u{:04x}", u)); }
                    }
                    c => o.push(c),
                }
            }
            o.push('"');
            o
        }
        Value::Array(xs) => format!("[{}]", xs.iter().map(ascii_json).collect::<Vec<_>>().join(", ")),
        Value::Object(m) => format!("{{{}}}", m.iter().map(|(k, x)| format!("{}: {}", ascii_json(&Value::String(k.clone())), ascii_json(x))).collect::<Vec<_>>().join(", ")),
        other => other.to_string(),
    }
}

fn q(s: &str) -> String { format!("'{}'", s.replace('\'', "''")) }

fn walk(blocks: &[Value], parent: Option<&str>, verts: &mut HashMap<String, Vert>, order: &mut Vec<String>, edges: &mut BTreeSet<(String, String, String)>) {
    for (i, b) in blocks.iter().enumerate() {
        let name = b["name"].as_str().map(str::to_string).unwrap_or_else(|| i.to_string());
        let bid = b["id"].as_str().map(str::to_string)
            .unwrap_or_else(|| format!("block:{}:{}", parent.unwrap_or(""), name));
        if !verts.contains_key(&bid) {
            let meta = ["cohesion", "domain", "layer", "depth"].iter()
                .filter_map(|k| b.get(*k).filter(|x| !x.is_null()).map(|x| (*k, x.clone()))).collect();
            verts.insert(bid.clone(), Vert { kind: b["topology_level"].as_str().unwrap_or("Block").into(),
                label: b["name"].as_str().unwrap_or("").into(), meta, block: parent.map(str::to_string) });
            order.push(bid.clone());
        }
        if let Some(p) = parent { edges.insert((p.into(), bid.clone(), "CONTAINS".into())); }
        let bdepth = b["depth"].as_i64().unwrap_or(0);
        for n in b["nodes"].as_array().map(|v| v.as_slice()).unwrap_or(&[]) {
            let nid = n["id"].as_str().unwrap_or_else(|| die("node without id")).to_string();
            if !verts.contains_key(&nid) {
                verts.insert(nid.clone(), Vert { kind: n["topology_level"].as_str().unwrap_or("Node").into(),
                    label: n["action"].as_str().unwrap_or("").into(), meta: vec![], block: Some(bid.clone()) });
                order.push(nid.clone());
            }
            // keep the deepest block that holds the node
            let cur = verts[&nid].block.clone();
            let cur_depth = cur.as_ref().and_then(|c| verts.get(c))
                .and_then(|v| v.meta.iter().find(|(k, _)| *k == "depth").and_then(|(_, x)| x.as_i64())).unwrap_or(0);
            if bdepth >= cur_depth { verts.get_mut(&nid).unwrap().block = Some(bid.clone()); }
            edges.insert((bid.clone(), nid.clone(), "CONTAINS".into()));
            let mut link = |list: &Value, kind: &str, rel: &str, block: Option<String>| {
                for x in list.as_array().map(|v| v.as_slice()).unwrap_or(&[]) {
                    let xid = x.as_str().unwrap_or("").to_string();
                    if !verts.contains_key(&xid) {
                        let label: String = xid.chars().skip(2).collect();
                        verts.insert(xid.clone(), Vert { kind: kind.into(), label, meta: vec![], block: block.clone() });
                        order.push(xid.clone());
                    }
                    edges.insert((nid.clone(), xid, rel.into()));
                }
            };
            link(&n["data_connections"], "Data", "CONNECTS_TO", Some(bid.clone()));
            link(&n["access"], "Access", "REQUIRES", None);
            link(&n["events"], "Event", "EMITS", None);
        }
        if let Some(subs) = b["sub_blocks"].as_array() { walk(subs, Some(&bid), verts, order, edges); }
    }
}

fn cmd_sql(a: &[String]) {
    if a.len() < 3 { die("usage: fm-build sql <output.json> <load.sql> <ids.json> [--base N] [--graph-rels R1,R2]") }
    let mut base: i64 = 1000;
    let mut graph_rels: BTreeSet<String> = ["CONNECTS_TO".to_string()].into();
    let mut i = 3;
    while i < a.len() {
        match a[i].as_str() {
            "--base" => { base = a.get(i + 1).and_then(|x| x.parse().ok()).unwrap_or_else(|| die("--base needs a number")); i += 2; }
            "--graph-rels" => { graph_rels = a.get(i + 1).unwrap_or_else(|| die("--graph-rels needs a list")).split(',').map(str::to_string).collect(); i += 2; }
            other => die(&format!("unknown option {other}")),
        }
    }
    let blocks: Value = serde_json::from_str(&read(&a[0])).unwrap_or_else(|e| die(&format!("{}: {e}", a[0])));
    let (mut verts, mut order, mut edges) = (HashMap::new(), Vec::new(), BTreeSet::new());
    walk(blocks.as_array().map(|v| v.as_slice()).unwrap_or(&[]), None, &mut verts, &mut order, &mut edges);

    let mut sids: Vec<&String> = verts.keys().collect();
    sids.sort_by(|x, y| (!x.starts_with("block"), *x).cmp(&(!y.starts_with("block"), *y)));
    let vid: BTreeMap<&str, i64> = sids.iter().enumerate().map(|(k, s)| (s.as_str(), base + k as i64)).collect();
    let n_graph = 2 * edges.iter().filter(|e| graph_rels.contains(&e.2)).count();
    if vid.len() > 512 { die(&format!("{} vertices > KoshaDB limit 512", vid.len())) }
    if n_graph > 2048 { die(&format!("{n_graph} directed edges > KoshaDB limit 2048")) }

    let mut out = vec![
        "CREATE TABLE fm_vertex (vid BIGINT PRIMARY KEY, sid TEXT, kind TEXT, label TEXT, block BIGINT, meta JSONB);".to_string(),
        "CREATE TABLE fm_edge (src BIGINT, dst BIGINT, rel TEXT);".to_string(),
        "BEGIN;".to_string(),
    ];
    for s in &sids {
        let v = &verts[s.as_str()];
        let meta = format!("{{{}}}", v.meta.iter().map(|(k, x)| format!("\"{k}\": {}", ascii_json(x))).collect::<Vec<_>>().join(", "));
        let blk = v.block.as_deref().and_then(|b| vid.get(b)).map(|n| n.to_string()).unwrap_or_else(|| "NULL".into());
        out.push(format!("INSERT INTO fm_vertex VALUES ({}, {}, {}, {}, {}, {});", vid[s.as_str()], q(s), q(&v.kind), q(&v.label), blk, q(&meta)));
    }
    for (s, d, r) in &edges { out.push(format!("INSERT INTO fm_edge VALUES ({}, {}, {});", vid[s.as_str()], vid[d.as_str()], q(r))); }
    out.push("COMMIT;".into());
    let weight = |r: &str| if r == "CONTAINS" { 2 } else { 1 };
    for (s, d, r) in edges.iter().filter(|e| graph_rels.contains(&e.2)) {
        for (x, y) in [(s, d), (d, s)] {
            out.push(format!("SELECT * FROM cypher('g', $$ CREATE ({})-[:{} {{w: {}}}]->({}) $$) AS (e agtype);", vid[x.as_str()], r, weight(r), vid[y.as_str()]));
        }
    }
    write(&a[1], &(out.join("\n") + "\n"));
    let ids = format!("{{\n{}\n}}", sids.iter().map(|s| format!(" {}: {}", ascii_json(&Value::String((*s).clone())), vid[s.as_str()])).collect::<Vec<_>>().join(",\n"));
    write(&a[2], &ids);
    let mut kinds: Vec<(String, usize)> = Vec::new();
    for s in &order {
        let k = &verts[s].kind;
        match kinds.iter_mut().find(|(n, _)| n == k) { Some(e) => e.1 += 1, None => kinds.push((k.clone(), 1)) }
    }
    let kinds = kinds.iter().map(|(k, n)| format!("'{k}': {n}")).collect::<Vec<_>>().join(", ");
    eprintln!("-- {} vertices {{{kinds}}}, {} relations, {n_graph} directed graph edges", vid.len(), edges.len());
}

// ---- resolve / name ----------------------------------------------------------------------------------------

fn load_ids(path: &str) -> BTreeMap<String, i64> {
    serde_json::from_str(&read(path)).unwrap_or_else(|e| die(&format!("{path}: {e}")))
}

fn cmd_resolve(a: &[String]) {
    if a.len() < 2 { die("usage: fm-build resolve <ids.json> <queries.sql>") }
    let ids = load_ids(&a[0]);
    let text = read(&a[1]);
    let mut out = String::from("\\timing on\n");
    let mut rest = text.as_str();
    while let Some(p) = rest.find("{{") {
        out.push_str(&rest[..p]);
        let end = rest[p..].find("}}").unwrap_or_else(|| die("unclosed {{")) + p;
        let key = &rest[p + 2..end];
        out.push_str(&ids.get(key).unwrap_or_else(|| die(&format!("no vertex named {key}"))).to_string());
        rest = &rest[end + 2..];
    }
    out.push_str(rest);
    print!("{out}\n");
}

fn cmd_name(a: &[String]) {
    if a.len() < 2 { die("usage: fm-build name <ids.json> <psql output>") }
    let names: HashMap<i64, String> = load_ids(&a[0]).into_iter().map(|(k, v)| (v, k)).collect();
    let text = read(&a[1]);
    let chars: Vec<char> = text.chars().collect();
    let mut out = String::new();
    let mut i = 0;
    while i < chars.len() {
        let boundary_before = i == 0 || !(chars[i - 1].is_alphanumeric() || chars[i - 1] == '_');
        if boundary_before && i + 4 <= chars.len() && chars[i] == '1' && chars[i..i + 4].iter().all(|c| c.is_ascii_digit())
            && (i + 4 == chars.len() || !(chars[i + 4].is_alphanumeric() || chars[i + 4] == '_')) {
            let n: i64 = chars[i..i + 4].iter().collect::<String>().parse().unwrap();
            match names.get(&n) { Some(s) => out.push_str(s), None => out.extend(&chars[i..i + 4]) }
            i += 4;
        } else {
            out.push(chars[i]);
            i += 1;
        }
    }
    print!("{out}\n");
}

fn main() {
    let a: Vec<String> = std::env::args().collect();
    match a.get(1).map(String::as_str) {
        Some("graph") => cmd_graph(&a[2..]),
        Some("sql") => cmd_sql(&a[2..]),
        Some("resolve") => cmd_resolve(&a[2..]),
        Some("name") => cmd_name(&a[2..]),
        _ => die("usage: fm-build graph|sql|resolve|name ... (see the comment at the top of src/main.rs)"),
    }
}
