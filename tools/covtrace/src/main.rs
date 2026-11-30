//! covtrace: coverage tables from BRV32P +pipe= traces.
//!
//! usage: covtrace [--json FILE] [--holes] SOURCE=TRACE [SOURCE=TRACE ...]
//! Several traces may share one SOURCE name (directed, isa, random): their counts add.
//! Prints, per bin set, the cells hit and the total for each source and for all together,
//! then (with --holes) every cell no source hit.
use covtrace::Cov;
use std::collections::BTreeMap;
use std::fs::File;
use std::io::BufReader;

fn main() {
    let mut json = None;
    let mut holes = false;
    let mut srcs: BTreeMap<String, Cov> = BTreeMap::new();
    let mut args = std::env::args().skip(1);
    while let Some(a) = args.next() {
        match a.as_str() {
            "--json" => json = args.next(),
            "--holes" => holes = true,
            _ => {
                let Some((name, path)) = a.split_once('=') else {
                    eprintln!("covtrace: expected SOURCE=TRACE, got {a}");
                    std::process::exit(2);
                };
                let f = File::open(path).unwrap_or_else(|e| {
                    eprintln!("covtrace: {path}: {e}");
                    std::process::exit(2)
                });
                srcs.entry(name.to_string()).or_insert_with(Cov::new).add_reader(BufReader::new(f));
            }
        }
    }
    let mut all = Cov::new();
    for c in srcs.values() {
        all.merge(c);
    }
    let sets: Vec<&str> = all.sets.keys().copied().collect();
    println!("| bin set | {} | all |", srcs.keys().cloned().collect::<Vec<_>>().join(" | "));
    println!("|---|{}---|", "---|".repeat(srcs.len()));
    for s in &sets {
        let cells: Vec<String> = srcs
            .values()
            .map(|c| {
                let (h, n) = c.closure(s);
                if *s == "cache" && c.cache_lines == 0 { "no data".to_string() } else { format!("{h}/{n}") }
            })
            .collect();
        let (h, n) = all.closure(s);
        if *s == "cache" && all.cache_lines == 0 {
            println!("| {s} | {} | no data |", cells.join(" | "));
        } else {
            println!("| {s} | {} | {h}/{n} ({:.1}%) |", cells.join(" | "), 100.0 * h as f64 / n as f64);
        }
    }
    for (n, c) in &srcs {
        println!("\n{n}: {} cycles, {} retired", c.cycles, c.retired);
    }
    if holes {
        for s in sets.iter().filter(|s| **s != "cache" || all.cache_lines > 0) {
            let empty: Vec<&String> = all.sets[s].iter().filter(|(_, v)| **v == 0).map(|(k, _)| k).collect();
            println!("\nempty cells in {s} ({}):", empty.len());
            for k in empty {
                println!("  {k}");
            }
        }
    }
    if let Some(p) = json {
        let mut o = String::from("{\n");
        let mut first = true;
        for (n, c) in srcs.iter().chain(std::iter::once((&"all".to_string(), &all))) {
            if !first {
                o.push_str(",\n");
            }
            first = false;
            o.push_str(&format!("\"{n}\": {{\"cycles\": {}, \"retired\": {}, \"sets\": {{", c.cycles, c.retired));
            let parts: Vec<String> = c
                .sets
                .iter()
                .map(|(s, m)| {
                    let cells: Vec<String> = m.iter().map(|(k, v)| format!("\"{k}\": {v}")).collect();
                    format!("\"{s}\": {{{}}}", cells.join(", "))
                })
                .collect();
            o.push_str(&parts.join(", "));
            o.push_str("}}");
        }
        o.push_str("\n}\n");
        std::fs::write(&p, o).unwrap_or_else(|e| {
            eprintln!("covtrace: {p}: {e}");
            std::process::exit(2)
        });
    }
}
