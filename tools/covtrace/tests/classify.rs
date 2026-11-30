use covtrace::*;

#[test]
fn classes_32bit() {
    assert_eq!(classify(0x00b50533), "alu"); // add a0,a0,a1
    assert_eq!(classify(0x02b50533), "mul"); // mul
    assert_eq!(classify(0x02b54533), "div"); // div
    assert_eq!(classify(0x00052503), "load"); // lw a0,0(a0)
    assert_eq!(classify(0x00a52023), "store"); // sw a0,0(a0)
    assert_eq!(classify(0x00b50463), "branch"); // beq a0,a1,+8
    assert_eq!(classify(0x008000ef), "jal");
    assert_eq!(classify(0x00008067), "jalr"); // ret
    assert_eq!(classify(0x34102f73), "csr"); // csrr t5,mepc
    assert_eq!(classify(0x00100073), "system"); // ebreak
    assert_eq!(classify(0x00000297), "lui_auipc");
    assert_eq!(classify(0x01028293), "alu_imm");
}

#[test]
fn classes_16bit() {
    assert_eq!(classify(0x4181), "c.alu"); // c.li
    assert_eq!(classify(0xa819), "c.jump"); // c.j
    assert_eq!(classify(0xc811), "c.branch"); // c.beqz
    assert_eq!(classify(0x4388), "c.load"); // c.lw
    assert_eq!(classify(0xcc30), "c.store"); // c.sw
}

fn line(valid_wb: u32, raw_wb: u32, rd_we: u32, rd_data: u32, trap: u32, cause: u32) -> String {
    format!(
        "1 80000000 1 0 0 0 | 0 00000000 00000000 | 0 00000000 00000000 0 0 0 0 | 0 00000000 00000000 0 0 0 0 | \
         {valid_wb} 80000000 {raw_wb:08x} {rd_we} 5 {rd_data:08x} | 0 0 0 0 0 0 0 0 0 0 {trap} 0 0 0 0 {cause:08x} 0 0"
    )
}

#[test]
fn value_and_trap_bins() {
    let mut c = Cov::new();
    assert!(c.line(&line(1, 0x00b50533, 1, 0, 0, 0)));
    assert!(c.line(&line(1, 0x00b50533, 1, 0x8000_0000, 0, 0)));
    assert!(c.line(&line(0, 0, 0, 0, 1, 11)));
    assert!(!c.line("# header"));
    assert_eq!(c.sets["value"]["alu x zero"], 1);
    assert_eq!(c.sets["value"]["alu x int_min"], 1);
    assert_eq!(c.sets["trap"]["ecall_m"], 1);
    assert_eq!(c.retired, 2);
    let (h, n) = c.closure("value");
    assert_eq!((h, n), (2, 9 * 6));
}

#[test]
fn merge_adds() {
    let mut a = Cov::new();
    let mut b = Cov::new();
    a.line(&line(1, 0x00b50533, 1, 1, 0, 0));
    b.line(&line(1, 0x00b50533, 1, 1, 0, 0));
    a.merge(&b);
    assert_eq!(a.sets["value"]["alu x one"], 2);
}

fn cache_line(fields: &str) -> String {
    // 47 fields of the original model, fetch_wait, then ic_miss dc_hit dc_miss dc_evict dc_unc dc_store
    format!("{} 0 {fields}", ["0"; 47].join(" "))
}

#[test]
fn cache_cells_need_the_cache_fields() {
    let mut c = Cov::new();
    assert!(c.line(&cache_line("0 1 0 0 0 0"))); // load hit
    assert!(c.line(&cache_line("0 1 0 0 0 1"))); // store hit
    assert!(c.line(&cache_line("0 0 1 0 0 0"))); // load miss
    assert!(c.line(&cache_line("0 0 1 1 0 1"))); // store miss that evicts
    assert!(c.line(&cache_line("0 0 0 0 1 0"))); // uncached load
    assert!(c.line(&cache_line("1 0 0 0 0 0"))); // instruction-cache miss
    assert_eq!(c.cache_lines, 6);
    assert_eq!(c.closure("cache"), (6, 9));
    // an older trace line (no cache fields) leaves the set at "no data"
    let mut o = Cov::new();
    assert!(o.line(&["0"; 48].join(" ")));
    assert_eq!(o.cache_lines, 0);
}
