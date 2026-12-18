# SNKZ80 full-board Verilator harness - build rules in common/harness.mk (synced from VerilatorMaster_MiSTer)
#   make && ./obj/Vboard_tb --set=<set> --frames=300 --snap=60   ->  out/*.ppm
#   (a missing ROM bundle is built automatically by build_rom.py from ../games/mame/)
RTL   = ../rtl
QIP_SRC = 1
QIP_EXCLUDE = ../Arcade-SNKZ80.sv
SIM_SRC = board_tb.sv common/ram_sim.sv common/ddr_rom_sim.sv
POOL_MODS = t80sv[A-Za-z0-9_]*|ay8910sv[A-Za-z0-9_]*|ym3526sv[A-Za-z0-9_]*|fmsv[A-Za-z0-9_]*|snkwave[A-Za-z0-9_]*|dpram_dc
include common/harness.mk
lint:
	$(V) --lint-only -Wall -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED -Wno-PINCONNECTEMPTY -Wno-PINMISSING -Wno-TIMESCALEMOD --top-module $(TOP) $(SRC)
.PHONY: lint
