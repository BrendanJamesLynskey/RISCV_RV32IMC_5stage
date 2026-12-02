"""Hazard unit bench (combinational): forwarding priority and the x0 rule, the five stall causes and their priority,
mispredict and trap flushes. Inputs are drawn from a small register set so that register equalities are common."""
import cocotb
from cocotb.triggers import Timer
from hypothesis import strategies as st

import refmodels as ref
from bench_util import Cover, draw

REG = st.sampled_from([0, 1, 2, 3, 31])
BIT = st.integers(0, 1)
IN = dict(id_rs1=REG, id_rs2=REG, ex_rs1=REG, ex_rs2=REG, ex_rd=REG, ex_reg_wr=BIT, ex_mem_rd=BIT, ex_mul=BIT, ex_csr=BIT,
          ex_wb_sel=st.integers(0, 7), mem_rd=REG, mem_reg_wr=BIT, wb_rd=REG, wb_reg_wr=BIT, branch_mispredict=BIT,
          jump_ex=BIT, trap=BIT, muldiv_busy=BIT, acc_use=st.sampled_from([0, 0, 0, 1]))
OUT = ["fwd_rs1", "fwd_rs2", "stall_if", "stall_if_raw", "stall_id", "stall_ex", "flush_id", "flush_ex", "flush_mem"]


@cocotb.test()
async def hazard_random(dut):
    cov = Cover("hazard")
    cov.declare("fwd", [f"{rs}_{src}" for rs in ("rs1", "rs2") for src in ("none", "ex_mem", "mem_wb", "both_match_mem_wins", "x0_not_forwarded")])
    cov.declare("stall", ["muldiv", "load_use", "mul_use", "acc_use", "csr_use", "muldiv_over_load", "mispredict_clears_load_stall", "none"])
    cov.declare("flush", ["mispredict", "trap", "both", "load_bubble"])
    vecs = draw(st.fixed_dictionaries(IN), 6000, seed=41)
    # heavier on the cases that need several conditions at once
    vecs += draw(st.fixed_dictionaries({**IN, "id_rs1": st.just(1), "ex_rd": st.just(1), "ex_rs1": st.just(1), "mem_rd": st.just(1),
                                        "wb_rd": st.just(1)}), 1500, seed=42)
    for v in vecs:
        for k, val in v.items():
            getattr(dut, k).value = val
        await Timer(1, "ns")
        exp = ref.hazard(v)
        got = {k: int(getattr(dut, k).value) for k in OUT}
        assert got == {k: exp[k] for k in OUT}, f"inputs {v}\n got {got}\nwant {exp}"
        for rs in ("rs1", "rs2"):
            f = got["fwd_" + rs]
            cov.hit("fwd", f"{rs}_{['none', 'ex_mem', 'mem_wb'][f]}")
            src = v["ex_" + rs]
            if src == 0 and ((v["mem_rd"] == 0 and v["mem_reg_wr"]) or (v["wb_rd"] == 0 and v["wb_reg_wr"])): cov.hit("fwd", f"{rs}_x0_not_forwarded")
            if src != 0 and v["mem_reg_wr"] and v["wb_reg_wr"] and v["mem_rd"] == src == v["wb_rd"]: cov.hit("fwd", f"{rs}_both_match_mem_wins")
        use = lambda: v["ex_rd"] != 0 and v["ex_rd"] in (v["id_rs1"], v["id_rs2"])
        if v["muldiv_busy"]:
            cov.hit("stall", "muldiv")
            if v["ex_mem_rd"] and use(): cov.hit("stall", "muldiv_over_load")
        elif v["ex_mem_rd"] and use(): cov.hit("stall", "load_use")
        elif v["ex_mul"] and use(): cov.hit("stall", "mul_use")
        elif v["acc_use"] and not (v["ex_csr"] and use()): cov.hit("stall", "acc_use")
        elif v["ex_csr"] and use(): cov.hit("stall", "csr_use")
        else: cov.hit("stall", "none")
        if v["branch_mispredict"] and not v["muldiv_busy"] and v["ex_mem_rd"] and use(): cov.hit("stall", "mispredict_clears_load_stall")
        if v["branch_mispredict"]: cov.hit("flush", "mispredict")
        if v["trap"]: cov.hit("flush", "trap")
        if v["trap"] and v["branch_mispredict"]: cov.hit("flush", "both")
        if exp["flush_ex"] and not v["branch_mispredict"]: cov.hit("flush", "load_bubble")
    cov.close()


@cocotb.test()
async def hazard_invariants(dut):
    """Properties that hold for every input, checked without the model: a stall of IF always comes with ID; a mispredict
    never leaves IF or ID stalled; x0 is never forwarded; a flush of MEM only ever comes from a trap."""
    for v in draw(st.fixed_dictionaries(IN), 3000, seed=43):
        for k, val in v.items():
            getattr(dut, k).value = val
        await Timer(1, "ns")
        g = {k: int(getattr(dut, k).value) for k in OUT}
        assert g["stall_if"] == g["stall_id"]
        if v["branch_mispredict"]: assert not g["stall_if"] and not g["stall_id"] and g["flush_id"] and g["flush_ex"]
        if v["ex_rs1"] == 0: assert g["fwd_rs1"] == 0
        assert g["flush_mem"] == v["trap"]
