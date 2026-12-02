# config_sky130hd.mk — brv32p_core through OpenROAD-flow-scripts on SkyWater ASAP7 (7 nm predictive PDK, 7.5-track cells).
# Run with asic/run_orfs.sh asap7 (Docker image pinned there). Paths are inside the container: the
# repository is mounted read-only at /work/src.
export DESIGN_NICKNAME = brv32p_core
export DESIGN_NAME     = brv32p_core
export PLATFORM        = asap7

export VERILOG_FILES = $(sort $(wildcard /work/src/rtl/core/*.v)) \
    /work/src/rtl/periph/zkr_entropy.v /work/src/rtl/periph/zkr_health.v /work/src/rtl/periph/zkr_noise_model.v
export VERILOG_INCLUDE_DIRS = /work/src/rtl/pkg
export SDC_FILE = /work/src/asic/constraint.sdc

export CLK_PERIOD ?= 1000
export CORE_UTILIZATION = 40
export CORE_ASPECT_RATIO = 1
export CORE_MARGIN = 2
export PLACE_DENSITY_LB_ADDON = 0.20
export TNS_END_PERCENT = 100
