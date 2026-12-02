# config_sky130hd.mk — brv32p_core through OpenROAD-flow-scripts on SkyWater sky130 (high-density cells).
# Run with asic/run_orfs.sh sky130hd (Docker image pinned there). Paths are inside the container: the
# repository is mounted read-only at /work/src.
export DESIGN_NICKNAME = brv32p_core
export DESIGN_NAME     = brv32p_core
export PLATFORM        = sky130hd

export VERILOG_FILES = $(sort $(wildcard /work/src/rtl/core/*.v)) \
    /work/src/rtl/periph/zkr_entropy.v /work/src/rtl/periph/zkr_health.v /work/src/rtl/periph/zkr_noise_model.v
export VERILOG_INCLUDE_DIRS = /work/src/rtl/pkg
export SDC_FILE = /work/src/asic/constraint.sdc

export CLK_PERIOD ?= 10.0
export CORE_UTILIZATION = 45
export PLACE_DENSITY_LB_ADDON = 0.20
export TNS_END_PERCENT = 100
