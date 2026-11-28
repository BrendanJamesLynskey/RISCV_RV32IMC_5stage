FAILING_CHECKS = ["insn_sra_ch0", "insn_srai_ch0", "insn_c_srai_ch0"]
WHERE = "alu.v: ALU_SRA uses a >> b[4:0] (a logical shift) instead of $signed(a) >>> b[4:0]"
WHAT = "An arithmetic right shift of a negative value fills the top bits with zeros instead of copies of the sign bit."
