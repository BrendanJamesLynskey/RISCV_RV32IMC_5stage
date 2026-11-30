"""pytest exercises/v4e2_override -q                  your irq_driver_glitch.svh (the stub fails)
COURSE_SOLUTIONS=1 pytest exercises/v4e2_override    the reference solution (passes)

This checks the structure of the SystemVerilog (class names, the base classes, the registration, the override, the forced
width). To run it for real, add the file to tests/uvm/brv32p_uvm_pkg.sv after the tests and use +UVM_TESTNAME=t_irq_glitch.
"""
import os
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def src():
    d = "solutions" if os.environ.get("COURSE_SOLUTIONS") else "exercises"
    t = (ROOT / d / "v4e2_override" / "irq_driver_glitch.svh").read_text()
    return re.sub(r"//[^\n]*", "", t)          # comments do not count


def test_driver_class():
    t = src()
    assert re.search(r"class\s+irq_driver_glitch\s+extends\s+irq_driver\s*;", t)
    assert re.search(r"`uvm_component_utils\s*\(\s*irq_driver_glitch\s*\)", t)
    assert re.search(r"task\s+run_phase\s*\(\s*uvm_phase\s+phase\s*\)", t)


def test_width_forced_to_one():
    t = src()
    assert re.search(r"width\s*=\s*1\b", t) or re.search(r"width\s*==\s*1\b", t)


def test_test_class_overrides_in_the_factory():
    t = src()
    assert re.search(r"class\s+t_irq_glitch\s+extends\s+t_irq_ext\s*;", t)
    assert re.search(r"`uvm_component_utils\s*\(\s*t_irq_glitch\s*\)", t)
    m = re.search(r"function\s+void\s+build_phase\s*\(\s*uvm_phase\s+phase\s*\)\s*;(.*?)endfunction", t, re.S)
    assert m, "t_irq_glitch needs a build_phase"
    body = m.group(1)
    assert re.search(r"set_type_override_by_type\s*\(\s*irq_driver::get_type\(\)\s*,\s*irq_driver_glitch::get_type\(\)", body)
    assert body.index("set_type_override_by_type") < body.index("super.build_phase")   # the override comes before the environment is built
