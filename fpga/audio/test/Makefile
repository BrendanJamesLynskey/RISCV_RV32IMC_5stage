# cocotb bench for the audio blocks: make -C fpga/audio/test   (Icarus)
TOPLEVEL_LANG = verilog
VERILOG_SOURCES = $(wildcard $(PWD)/../rtl/*.v)
TOPLEVEL = audio_subsystem
COCOTB_TEST_MODULES = test_audio
SIM ?= icarus
COMPILE_ARGS += -g2005 -Paudio_subsystem.WAKE=400
export PYTHONPATH := $(PWD)/../model:$(PYTHONPATH)
include $(shell cocotb-config --makefiles)/Makefile.sim
