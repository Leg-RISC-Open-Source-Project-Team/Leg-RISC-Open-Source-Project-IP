VERILATOR ?= verilator
PYTHON ?= python3
CORES := radix-max9-ultra leg-scu leg-slc leg-fabric-mc radix-embedded0 radix-embedded0plus radix-embedded3 radix-rt4 radix-max0 radix-max0-performance radix-max9 radix-max9-performance radix-max0-plus
TOP_leg-scu := leg_scu
RTL_leg-scu := cores/leg-scu/rtl/leg_scu.sv cores/leg-scu/rtl/leg_write_arbiter.sv
TOP_leg-slc := leg_slc
RTL_leg-slc := cores/leg-slc/rtl/leg_slc.sv
TOP_leg-fabric-mc := leg_fabric_mc
RTL_leg-fabric-mc := cores/leg-fabric-mc/rtl/leg_fabric_mc.sv
TOP_radix-embedded0 := radix_embedded0_core
RTL_radix-embedded0 := cores/radix-embedded3/rtl/legv7_pkg.sv cores/radix-embedded3/rtl/legv7_alu_shifter.sv cores/radix-embedded3/rtl/legv7_a32_decoder.sv cores/radix-embedded3/rtl/legv7_t32_decoder.sv cores/radix-embedded0/rtl/radix_embedded0_core.sv
TOP_radix-embedded0plus := radix_embedded0plus_core
RTL_radix-embedded0plus := cores/radix-embedded3/rtl/legv7_pkg.sv cores/radix-embedded3/rtl/legv7_alu_shifter.sv cores/radix-embedded3/rtl/legv7_a32_decoder.sv cores/radix-embedded3/rtl/legv7_t32_decoder.sv cores/leg-fabric-mc/rtl/leg_fabric_mc.sv cores/radix-embedded0plus/rtl/radix_embedded0plus_core.sv
TOP_radix-embedded3 := radix_embedded3_core
RTL_radix-embedded3 := cores/radix-embedded3/rtl/legv7_pkg.sv cores/radix-embedded3/rtl/legv7_alu_shifter.sv cores/radix-embedded3/rtl/legv7_a32_decoder.sv cores/radix-embedded3/rtl/legv7_t32_decoder.sv cores/radix-embedded3/rtl/embedded3_core.sv cores/radix-embedded3/rtl/radix_embedded3_core.sv
TOP_radix-rt4 := radix_rt4_core
RTL_radix-rt4 := cores/radix-rt4/rtl/legv7_pkg.sv cores/radix-rt4/rtl/legv7_alu_shifter.sv cores/radix-rt4/rtl/legv7_a32_decoder.sv cores/radix-rt4/rtl/legv7_t32_decoder.sv cores/radix-rt4/rtl/rt4_core.sv cores/radix-rt4/rtl/radix_rt4_core.sv
TOP_radix-max0 := radix_max0_core
RTL_radix-max0 := cores/radix-embedded3/rtl/legv7_pkg.sv cores/radix-embedded3/rtl/legv7_alu_shifter.sv cores/radix-embedded3/rtl/legv7_a32_decoder.sv cores/radix-embedded3/rtl/legv7_t32_decoder.sv cores/radix-max9/rtl/legv7_vfp_unit.sv cores/radix-max0/rtl/radix_max0_a32_decoder.sv cores/radix-max0/rtl/radix_max0_core.sv
TOP_radix-max0-performance := radix_max0_perf_core
RTL_radix-max0-performance := cores/radix-embedded3/rtl/legv7_pkg.sv cores/radix-embedded3/rtl/legv7_alu_shifter.sv cores/radix-embedded3/rtl/legv7_a32_decoder.sv cores/radix-embedded3/rtl/legv7_t32_decoder.sv cores/leg-scu/rtl/leg_scu.sv cores/radix-max0-performance/rtl/radix_max0_perf_vfp.sv cores/radix-max0-performance/rtl/radix_max0_perf_dual_decoder.sv cores/radix-max0-performance/rtl/radix_max0_perf_core.sv
TOP_radix-max9 := radix_max9_core
RTL_radix-max9 := cores/radix-max9/rtl/legv7_pkg.sv cores/radix-max9/rtl/legv7_alu_shifter.sv cores/radix-max9/rtl/legv7_a32_decoder.sv cores/radix-max9/rtl/legv7_t32_decoder.sv cores/radix-max9/rtl/legv7_vfp_unit.sv cores/radix-max9/rtl/leg_fast_div.sv cores/radix-max9/rtl/leg_bp_tagescl.sv cores/radix-max9/rtl/leg_dsb_cache.sv cores/radix-max9/rtl/leg_mmu_tlb.sv cores/radix-max9/rtl/leg_cache_hier.sv cores/radix-max9/rtl/max9_core.sv cores/radix-max9/rtl/radix_max9_core.sv
TOP_radix-max9-performance := radix_max9_performance_core
RTL_radix-max9-performance := cores/radix-max9/rtl/legv7_pkg.sv cores/radix-max9/rtl/legv7_alu_shifter.sv cores/radix-max9/rtl/legv7_a32_decoder.sv cores/radix-max9/rtl/legv7_t32_decoder.sv cores/radix-max9/rtl/legv7_vfp_unit.sv cores/radix-max9/rtl/leg_fast_div.sv cores/radix-max9/rtl/leg_bp_tagescl.sv cores/radix-max9/rtl/leg_dsb_cache.sv cores/radix-max9/rtl/leg_mmu_tlb.sv cores/radix-max9/rtl/leg_cache_hier.sv cores/radix-max9/rtl/max9_core.sv cores/radix-max9-performance/rtl/radix_max9_performance_core.sv
TOP_radix-max0-plus := radix_max0_plus_core
RTL_radix-max0-plus := cores/radix-embedded3/rtl/legv7_pkg.sv cores/radix-embedded3/rtl/legv7_alu_shifter.sv cores/radix-embedded3/rtl/legv7_a32_decoder.sv cores/radix-embedded3/rtl/legv7_t32_decoder.sv cores/leg-scu/rtl/leg_scu.sv cores/radix-max0-performance/rtl/radix_max0_perf_vfp.sv cores/radix-max0-performance/rtl/radix_max0_perf_dual_decoder.sv cores/radix-max0-performance/rtl/radix_max0_perf_core.sv cores/radix-max0-plus/rtl/radix_max0_plus_core.sv

TOP_radix-max9-ultra := radix_max9_ultra_core
RTL_radix-max9-ultra := cores/radix-max9/rtl/legv7_pkg.sv cores/radix-max9/rtl/legv7_alu_shifter.sv cores/radix-max9/rtl/legv7_a32_decoder.sv cores/radix-max9/rtl/legv7_t32_decoder.sv cores/radix-max9/rtl/legv7_vfp_unit.sv cores/radix-max9/rtl/leg_fast_div.sv cores/radix-max9/rtl/leg_bp_tagescl.sv cores/radix-max9/rtl/leg_dsb_cache.sv cores/radix-max9/rtl/leg_mmu_tlb.sv cores/radix-max9/rtl/leg_cache_hier.sv cores/radix-max9/rtl/max9_core.sv cores/radix-max9-ultra/rtl/radix_max9_ultra_core.sv

.PHONY: lint sim prim lockstep
lint:
	@set -e; $(foreach c,$(CORES),$(VERILATOR) --lint-only --sv -Wno-lint -Wno-TIMESCALEMOD -Wno-UNOPTFLAT --top-module $(TOP_$(c)) $(RTL_$(c));)
	$(VERILATOR) --lint-only --sv --top-module leg_write_arbiter cores/leg-scu/rtl/leg_write_arbiter.sv

sim:
	mkdir -p build
	$(VERILATOR) --binary --timing --sv -Wno-lint -Wno-TIMESCALEMOD -Wno-UNOPTFLAT --Mdir build/scu --top-module tb_leg_scu $(RTL_leg-scu) cores/leg-scu/tb/tb_leg_scu.sv
	build/scu/Vtb_leg_scu
	$(VERILATOR) --binary --timing --sv -Wno-TIMESCALEMOD -Werror-WIDTH -Werror-LATCH --Mdir build/slc --top-module tb_leg_slc $(RTL_leg-slc) cores/leg-slc/tb/tb_leg_slc.sv
	build/slc/Vtb_leg_slc
	$(VERILATOR) --binary --timing --sv -Wno-lint -Wno-TIMESCALEMOD --Mdir build/bp --top-module tb_bp_tagescl cores/radix-max9/rtl/leg_bp_tagescl.sv verification/legv7max/benchmark/tb_bp_tagescl.sv
	build/bp/Vtb_bp_tagescl
	$(VERILATOR) --binary --timing --sv -Wno-lint -Wno-TIMESCALEMOD --Mdir build/memsub --top-module tb_mem_subsys cores/radix-max9/rtl/legv7_pkg.sv cores/radix-max9/rtl/leg_dsb_cache.sv cores/radix-max9/rtl/leg_mmu_tlb.sv cores/radix-max9/rtl/leg_cache_hier.sv verification/legv7max/tb_mem_subsys.sv
	build/memsub/Vtb_mem_subsys
	$(VERILATOR) --binary --timing --sv -Wno-TIMESCALEMOD -Werror-WIDTH -Werror-LATCH --Mdir build/fastdiv --top-module tb_fast_div cores/radix-max9/rtl/leg_fast_div.sv verification/legv7max/tb_fast_div.sv
	build/fastdiv/Vtb_fast_div

prim:
	LEG_SIM=verilator $(PYTHON) common/prim/check.py

lockstep:
	$(PYTHON) verification/legv7max/run.py
