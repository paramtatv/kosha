//! fm-build: ATF markdown -> FastMemory topology JSON, plus timed SearchMemory queries.
//! ATF sections are read with `ingest::ingest(Format::Atf)` (on FastMemory HEAD 8989fa5 `parser::parse_markdown`
//! reads only entity tags such as `(Function X)`); edges and clustering are built as the CLI's build command does:
//! F_ -> D_/A_/E_ edges, then `cluster::run_louvain_inline`.
//! Usage: fm-build <input.atf.md> <output.json> [query ...]
use std::time::Instant;

fn main() {
    let a: Vec<String> = std::env::args().collect();
    let src = std::fs::read_to_string(&a[1]).expect("read input");
    let t0 = Instant::now();
    let mut np = 0usize;
    let ing = fastmemory::ingest::ingest(&src, fastmemory::ingest::Format::Atf, &a[1], &mut np);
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
    std::fs::write(&a[2], &json).expect("write output");
    let blocks: serde_json::Value = serde_json::from_str(&json).unwrap();
    eprintln!("atfs={} edges={} blocks={} build_us={}", atfs.len(), edges.len(), blocks.as_array().map_or(0, |b| b.len()), build_us);

    let docs: Vec<(String, String)> = atfs.iter().map(|x| (format!("## [ID: {}]\n**Action:** {}\n**Logic:** {}", x.id, x.action, x.logic), x.id.clone())).collect();
    let mem = fastmemory::search::Memory::from_documents(&docs);
    for q in &a[3..] {
        let mut ts = Vec::new();
        let mut r = None;
        for _ in 0..200 { let t = Instant::now(); r = Some(mem.search(q, 3)); ts.push(t.elapsed().as_nanos()); }
        ts.sort();
        let r = r.unwrap();
        let v = serde_json::to_value(&r).unwrap_or_default();
        let top: Vec<String> = v["hits"].as_array().map(|h| h.iter().take(3).map(|x| x["id"].as_str().unwrap_or("").to_string()).collect()).unwrap_or_default();
        println!("{}{}\tmedian_us={:.1}\tstage={}\ttop={:?}\tcorrections={}", q, "", ts[ts.len()/2] as f64 / 1000.0, v["stage"], top, v["corrections"]);
    }
}
