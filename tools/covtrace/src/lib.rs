//! Functional coverage from a BRV32P `+pipe=` trace (format "brv32p pipe v1",
//! written by tests/isa/tb_isa.v, described in doc/pipeline_trace.md).
//!
//! One line per cycle, 47 fields once the `|` separators are dropped. The
//! coverage model has six bin sets, each a cross of two small enumerations (the `cache` set,
//! listed last, needs the cache-event fields):
//!
//! * `value`   instruction class x result corner value (at write-back)
//! * `fwd`     forwarding source and operand x consumer class (leaving EX)
//! * `stall`   stall or flush cause x pipeline stage it holds or squashes
//! * `branch`  control-flow class x mispredicted or not (leaving EX)
//! * `trap`    trap cause (machine trap entries)
//!
//! * `cache`   cache outcome (hit, miss, evict, uncached) x access (load, store), plus instruction-cache misses.
//!   It needs the six cache-event fields appended to a trace line (fields 48 to 53, after fetch_wait). A trace without them (an older
//!   one) gives "no data" for this set rather than empty cells, so a hole in the model is not mistaken for a hole
//!   in the tests.

use std::collections::BTreeMap;

pub const NFIELDS: usize = 47;
/// A line with the six cache-event fields (ic_miss, dc_hit, dc_miss, dc_evict, dc_unc, dc_store) has this many.
pub const NFIELDS_CACHE: usize = 54;
pub const CACHE_OUTCOMES: [&str; 4] = ["hit", "miss", "evict", "uncached"];

/// Field indices in a trace line (separators removed).
mod f {
    pub const STALL_IF: usize = 29;
    pub const STALL_ID: usize = 30;
    pub const STALL_EX: usize = 31;
    pub const FLUSH_ID: usize = 32;
    pub const FLUSH_EX: usize = 33;
    pub const FLUSH_MEM: usize = 34;
    pub const MEM_STALL: usize = 35;
    pub const LOAD_USE: usize = 36;
    pub const MULDIV_BUSY: usize = 37;
    pub const MISPREDICT: usize = 38;
    pub const TRAP_ENTER: usize = 39;
    pub const IRQ_TAKE: usize = 41;
    pub const MRET: usize = 42;
    pub const FENCEI: usize = 43;
    pub const TRAP_CAUSE: usize = 44;
    pub const MUL_USE: usize = 45;
    pub const CSR_USE: usize = 46;
    pub const IMEM_STALL: usize = 4;
    pub const VALID_EX: usize = 9;
    pub const RAW_EX: usize = 11;
    pub const FWD_RS1: usize = 14;
    pub const FWD_RS2: usize = 15;
    pub const VALID_WB: usize = 23;
    pub const RAW_WB: usize = 25;
    pub const RD_WE: usize = 26;
    pub const RD_DATA: usize = 28;
    pub const IC_MISS: usize = 48;
    pub const DC_HIT: usize = 49;
    pub const DC_MISS: usize = 50;
    pub const DC_EVICT: usize = 51;
    pub const DC_UNC: usize = 52;
    pub const DC_STORE: usize = 53;
}

pub const CLASSES: [&str; 19] = [
    "alu", "alu_imm", "lui_auipc", "mul", "div", "load", "store", "branch", "jal", "jalr", "csr", "system",
    "fence", "c.alu", "c.load", "c.store", "c.branch", "c.jump", "c.other",
];
/// Classes that write a register with a data value (the value bins; link addresses of jal/jalr are not corner values) and classes that read one (the forwarding bins). A cell outside
/// these could never be hit, so it is not in the model.
pub const VALUE_CLASSES: [&str; 9] = ["alu", "alu_imm", "lui_auipc", "mul", "div", "load", "csr", "c.alu", "c.load"];
pub const CONSUMER_CLASSES: [&str; 13] = [
    "alu", "alu_imm", "mul", "div", "load", "store", "branch", "jalr", "csr", "c.alu", "c.load", "c.store", "c.branch",
];
pub const CORNERS: [&str; 6] = ["zero", "one", "all_ones", "int_max", "int_min", "other"];
pub const FWD_SRC: [&str; 4] = ["ex_mem.rs1", "ex_mem.rs2", "mem_wb.rs1", "mem_wb.rs2"];
pub const STALL_CAUSES: [&str; 6] = ["imem_stall", "load_use", "mul_use", "csr_use", "muldiv_busy", "mem_stall"];
pub const STALL_STAGES: [&str; 3] = ["stall_if", "stall_id", "stall_ex"];
pub const FLUSH_CAUSES: [&str; 5] = ["mispredict", "trap_enter", "mret", "fencei", "irq_take"];
pub const FLUSH_STAGES: [&str; 3] = ["flush_id", "flush_ex", "flush_mem"];
pub const CTRL_CLASSES: [&str; 6] = ["branch", "jal", "jalr", "c.branch", "c.jump", "c.jalr"];
pub const OUTCOMES: [&str; 2] = ["predicted", "mispredicted"];
pub const TRAPS: [(&str, u32); 7] = [
    ("illegal_instruction", 2),
    ("breakpoint", 3),
    ("load_misaligned", 4),
    ("store_misaligned", 6),
    ("ecall_m", 11),
    ("timer_interrupt", 0x8000_0007),
    ("external_interrupt", 0x8000_000b),
];

/// Class of an instruction word as the trace prints it (a 16-bit instruction has its upper half 0 or stale: the
/// low two bits decide).
pub fn classify(raw: u32) -> &'static str {
    if raw & 3 != 3 {
        let op = raw & 3;
        let f3 = (raw >> 13) & 7;
        return match (op, f3) {
            (0, 2) => "c.load",
            (0, 6) => "c.store",
            (2, 2) => "c.load",
            (2, 6) => "c.store",
            (1, 1) | (1, 5) => "c.jump",
            (1, 6) | (1, 7) => "c.branch",
            (2, 4) if (raw >> 12) & 1 == 0 && (raw >> 2) & 0x1f == 0 => "c.jump",
            (2, 4) if (raw >> 12) & 1 == 1 && (raw >> 2) & 0x1f == 0 && (raw >> 7) & 0x1f != 0 => "c.jump",
            (1, 0) | (1, 2) | (1, 3) | (1, 4) | (0, 0) | (2, 0) | (2, 4) => "c.alu",
            _ => "c.other",
        };
    }
    match (raw >> 2) & 0x1f {
        0x00 => "load",
        0x08 => "store",
        0x18 => "branch",
        0x1b => "jal",
        0x19 => "jalr",
        0x04 => "alu_imm",
        0x0c => {
            if (raw >> 25) & 0x7f == 1 {
                if (raw >> 12) & 7 < 4 { "mul" } else { "div" }
            } else {
                "alu"
            }
        }
        0x0d | 0x05 => "lui_auipc",
        0x1c => {
            if (raw >> 12) & 7 != 0 { "csr" } else { "system" }
        }
        0x03 => "fence",
        _ => "alu",
    }
}

/// Control-flow class for the branch bins: a compressed jalr/jr is "c.jalr".
fn ctrl_class(raw: u32) -> Option<&'static str> {
    let c = classify(raw);
    if raw & 3 != 3 && raw & 3 == 2 && (raw >> 13) & 7 == 4 && (raw >> 2) & 0x1f == 0 && (raw >> 7) & 0x1f != 0 {
        return Some("c.jalr");
    }
    CTRL_CLASSES.iter().copied().find(|x| *x == c)
}

fn corner(v: u32) -> &'static str {
    match v {
        0 => "zero",
        1 => "one",
        0xffff_ffff => "all_ones",
        0x7fff_ffff => "int_max",
        0x8000_0000 => "int_min",
        _ => "other",
    }
}

/// Counts per bin set; the key is the cell name. Every cell of every model is present (with 0) after `new`.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Cov {
    pub cycles: u64,
    pub retired: u64,
    /// cycles from traces that carry cache events
    pub cache_lines: u64,
    pub sets: BTreeMap<&'static str, BTreeMap<String, u64>>,
}

impl Cov {
    pub fn new() -> Self {
        let mut sets: BTreeMap<&'static str, BTreeMap<String, u64>> = BTreeMap::new();
        let v = sets.entry("value").or_default();
        for c in VALUE_CLASSES {
            for k in CORNERS {
                v.insert(format!("{c} x {k}"), 0);
            }
        }
        let w = sets.entry("fwd").or_default();
        for s in FWD_SRC {
            for c in CONSUMER_CLASSES {
                w.insert(format!("{s} x {c}"), 0);
            }
        }
        let s = sets.entry("stall").or_default();
        for c in STALL_CAUSES {
            for st in STALL_STAGES {
                s.insert(format!("{c} x {st}"), 0);
            }
        }
        for c in FLUSH_CAUSES {
            for st in FLUSH_STAGES {
                s.insert(format!("{c} x {st}"), 0);
            }
        }
        let b = sets.entry("branch").or_default();
        for c in CTRL_CLASSES {
            for o in OUTCOMES {
                b.insert(format!("{c} x {o}"), 0);
            }
        }
        let t = sets.entry("trap").or_default();
        for (n, _) in TRAPS {
            t.insert(n.to_string(), 0);
        }
        let k = sets.entry("cache").or_default();
        for o in CACHE_OUTCOMES {
            for a in ["load", "store"] {
                k.insert(format!("{o} x {a}"), 0);
            }
        }
        k.insert("icache miss".to_string(), 0);
        Cov { cycles: 0, retired: 0, cache_lines: 0, sets }
    }

    fn hit(&mut self, set: &'static str, cell: String) {
        if let Some(n) = self.sets.get_mut(set).and_then(|m| m.get_mut(&cell)) {
            *n += 1;
        }
    }

    /// Add one trace line. Returns false for a comment, a blank line or a short line.
    pub fn line(&mut self, line: &str) -> bool {
        if line.starts_with('#') {
            return false;
        }
        let t: Vec<&str> = line.split_whitespace().filter(|x| *x != "|").collect();
        if t.len() < NFIELDS {
            return false;
        }
        let d = |i: usize| t[i].parse::<u32>().unwrap_or(0);
        let h = |i: usize| u32::from_str_radix(t[i], 16).unwrap_or(0);
        self.cycles += 1;

        if d(f::VALID_WB) == 1 {
            self.retired += 1;
            if d(f::RD_WE) == 1 {
                self.hit("value", format!("{} x {}", classify(h(f::RAW_WB)), corner(h(f::RD_DATA))));
            }
        }
        if d(f::VALID_EX) == 1 && d(f::STALL_EX) == 0 {
            let cls = classify(h(f::RAW_EX));
            for (idx, nm) in [(f::FWD_RS1, "rs1"), (f::FWD_RS2, "rs2")] {
                let src = match d(idx) {
                    1 => "ex_mem",
                    2 => "mem_wb",
                    _ => continue,
                };
                self.hit("fwd", format!("{src}.{nm} x {cls}"));
            }
            if let Some(cc) = ctrl_class(h(f::RAW_EX)) {
                let o = if d(f::MISPREDICT) == 1 { "mispredicted" } else { "predicted" };
                self.hit("branch", format!("{cc} x {o}"));
            }
        }
        let causes = [
            ("imem_stall", d(f::IMEM_STALL)),
            ("load_use", d(f::LOAD_USE)),
            ("mul_use", d(f::MUL_USE)),
            ("csr_use", d(f::CSR_USE)),
            ("muldiv_busy", d(f::MULDIV_BUSY)),
            ("mem_stall", d(f::MEM_STALL)),
        ];
        let stages = [("stall_if", d(f::STALL_IF)), ("stall_id", d(f::STALL_ID)), ("stall_ex", d(f::STALL_EX))];
        for (c, cv) in causes {
            for (s, sv) in stages {
                if cv == 1 && sv == 1 {
                    self.hit("stall", format!("{c} x {s}"));
                }
            }
        }
        let fcauses = [
            ("mispredict", d(f::MISPREDICT)),
            ("trap_enter", d(f::TRAP_ENTER)),
            ("mret", d(f::MRET)),
            ("fencei", d(f::FENCEI)),
            ("irq_take", d(f::IRQ_TAKE)),
        ];
        let fstages = [("flush_id", d(f::FLUSH_ID)), ("flush_ex", d(f::FLUSH_EX)), ("flush_mem", d(f::FLUSH_MEM))];
        for (c, cv) in fcauses {
            for (s, sv) in fstages {
                if cv == 1 && sv == 1 {
                    self.hit("stall", format!("{c} x {s}"));
                }
            }
        }
        if t.len() >= NFIELDS_CACHE {
            self.cache_lines += 1;
            let acc = if d(f::DC_STORE) == 1 { "store" } else { "load" };
            for (idx, o) in [(f::DC_HIT, "hit"), (f::DC_UNC, "uncached")] {
                if d(idx) == 1 {
                    self.hit("cache", format!("{o} x {acc}"));
                }
            }
            if d(f::DC_MISS) == 1 {
                let o = if d(f::DC_EVICT) == 1 { "evict" } else { "miss" };
                self.hit("cache", format!("{o} x {acc}"));
            }
            if d(f::IC_MISS) == 1 {
                self.hit("cache", "icache miss".to_string());
            }
        }
        if d(f::TRAP_ENTER) == 1 {
            let cause = h(f::TRAP_CAUSE);
            if let Some((n, _)) = TRAPS.iter().find(|(_, c)| *c == cause) {
                self.hit("trap", n.to_string());
            }
        }
        true
    }

    pub fn add_reader<R: std::io::BufRead>(&mut self, r: R) {
        for l in r.lines().map_while(Result::ok) {
            self.line(&l);
        }
    }

    pub fn merge(&mut self, o: &Cov) {
        self.cycles += o.cycles;
        self.retired += o.retired;
        self.cache_lines += o.cache_lines;
        for (set, cells) in &o.sets {
            let mine = self.sets.entry(set).or_default();
            for (k, v) in cells {
                *mine.entry(k.clone()).or_insert(0) += v;
            }
        }
    }

    /// (hit cells, all cells) in a set.
    pub fn closure(&self, set: &str) -> (usize, usize) {
        let m = &self.sets[set];
        (m.values().filter(|v| **v > 0).count(), m.len())
    }
}
