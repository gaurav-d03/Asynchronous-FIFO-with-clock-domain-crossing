# make         four clock ratios with Icarus Verilog
# make cdc     same, with random per-bit skew on the clock crossings
# make reset   resets at random times during traffic
# make sizes   seven other FIFO sizes and warning thresholds at all four clock ratios, traffic and reset tests
# make badsize checks that unsupported sizes are refused at compile time
# make mutant  removes the gray coding and checks that "cdc" catches it
# make sva     all of the above traffic with the SystemVerilog assertions (Verilator 5+)
# make check   everything above
# make formal  mathematical proof with SymbiYosys (needs yosys, sby and z3)
# make wave    short run that writes wave.vcd for GTKWave

RATIOS = 5_7 7_5 11_3 3_11
# DATA_WIDTH_ADDR_WIDTH_ALMOST_FULL_SPACE_ALMOST_EMPTY_WORDS: 1 to 128-bit data, depths 4 to 1024,
# thresholds from 1 up to the largest allowed (depth - 1)
SIZES  = 1_4_1_1 8_2_3_3 32_2_1_2 8_3_4_3 64_5_8_4 16_8_32_255 128_10_1023_100
B      = build
IV     = iverilog -g2005
VL     = verilator --binary --assert --timing -Wno-fatal -Wno-TIMESCALEMOD -Wno-WIDTHEXPAND
wh     = $(word 1,$(subst _, ,$*))
rh     = $(word 2,$(subst _, ,$*))
# run a simulation, show its output, fail unless it printed PASS
run    = > $@.log 2>&1; cat $@.log; grep -q '^PASS' $@.log && ! grep -q 'Assertion failed' $@.log

.PHONY: all cdc reset sizes badsize mutant sva check formal wave clean
.SECONDARY:

all:    $(RATIOS:%=run-basic-%)
cdc:    $(RATIOS:%=run-cdc-%)
reset:  $(RATIOS:%=run-reset-%)
sva:    $(RATIOS:%=run-sva-%) $(RATIOS:%=run-svareset-%)
check:  all cdc reset sizes badsize mutant sva
sizes:  $(foreach s,$(SIZES),$(RATIOS:%=run-size-$(s)_%))

$(B):
	@mkdir -p $@

run-basic-%: | $(B)
	@$(IV) -P tb_async_fifo.WH=$(wh) -P tb_async_fifo.RH=$(rh) -o $(B)/basic_$* tb_async_fifo.v async_fifo.v
	@vvp -n $(B)/basic_$* $(subst $@,$(B)/$@,$(run))

run-cdc-%: | $(B)
	@$(IV) -DCDC_SIM -P tb_async_fifo.WH=$(wh) -P tb_async_fifo.RH=$(rh) -o $(B)/cdc_$* tb_async_fifo.v async_fifo.v
	@vvp -n $(B)/cdc_$* $(subst $@,$(B)/$@,$(run))

run-reset-%: | $(B)
	@$(IV) -DCDC_SIM -P tb_reset.WH=$(wh) -P tb_reset.RH=$(rh) -o $(B)/reset_$* tb_reset.v async_fifo_common_rst.v async_fifo.v
	@vvp -n $(B)/reset_$* $(subst $@,$(B)/$@,$(run))

# run-size-<one of SIZES>_<WH>_<RH>: one summary line per run
f      = $(word $(1),$(subst _, ,$*))
run-size-%: | $(B)
	@$(IV) -DCDC_SIM -P tb_async_fifo.DW=$(call f,1) -P tb_async_fifo.AW=$(call f,2) -P tb_async_fifo.AF=$(call f,3) -P tb_async_fifo.AE=$(call f,4) -P tb_async_fifo.WH=$(call f,5) -P tb_async_fifo.RH=$(call f,6) \
	  -o $(B)/size_$* tb_async_fifo.v async_fifo.v
	@$(IV) -DCDC_SIM -P tb_reset.DW=$(call f,1) -P tb_reset.AW=$(call f,2) -P tb_reset.AF=$(call f,3) -P tb_reset.AE=$(call f,4) -P tb_reset.WH=$(call f,5) -P tb_reset.RH=$(call f,6) \
	  -o $(B)/sizerst_$* tb_reset.v async_fifo_common_rst.v async_fifo.v
	@vvp -n $(B)/size_$*    > $(B)/size_$*.log
	@vvp -n $(B)/sizerst_$* > $(B)/sizerst_$*.log
	@for t in size sizerst; do l=$(B)/$${t}_$*.log; \
	  echo "`grep -E '^(PASS|FAIL)' $$l` `grep ' test: ' $$l`:`grep -E 'errors=[0-9]+$$' $$l`"; \
	  grep -q '^PASS' $$l || { grep ERROR $$l | head -5; exit 1; }; done

# each of these must fail to compile, with the message naming the parameter
badsize: | $(B)
	@for a in AW=1:ADDR_WIDTH AW=0:ADDR_WIDTH DW=0:DATA_WIDTH AF=0:ALMOST_FULL AF=16:ALMOST_FULL AE=0:ALMOST_EMPTY AE=16:ALMOST_EMPTY; do p=$${a%%:*}; \
	  if $(IV) -P tb_async_fifo.$$p -o $(B)/bad tb_async_fifo.v async_fifo.v > $(B)/bad.log 2>&1; \
	  then echo "FAIL: $$p was accepted"; exit 1; fi; \
	  grep -q "ERROR_async_fifo_$${a##*:}" $(B)/bad.log || { cat $(B)/bad.log; exit 1; }; \
	  echo "$$p refused: `grep -o 'ERROR_async_fifo_[A-Z_a-z0-9]*' $(B)/bad.log | head -1`"; done

run-sva-%: | $(B)
	@$(VL) -GWH=$(wh) -GRH=$(rh) --Mdir $(B)/sva_$* --top-module tb_async_fifo \
	  tb_async_fifo.v async_fifo.v async_fifo_sva.sv > $(B)/sva_$*.build.log 2>&1 || (cat $(B)/sva_$*.build.log; false)
	@$(B)/sva_$*/Vtb_async_fifo $(subst $@,$(B)/$@,$(run))

run-svareset-%: | $(B)
	@$(VL) -DCDC_SIM -GWH=$(wh) -GRH=$(rh) --Mdir $(B)/svareset_$* --top-module tb_reset \
	  tb_reset.v async_fifo_common_rst.v async_fifo.v async_fifo_sva.sv > $(B)/svareset_$*.build.log 2>&1 || (cat $(B)/svareset_$*.build.log; false)
	@$(B)/svareset_$*/Vtb_reset $(subst $@,$(B)/$@,$(run))

# Same FIFO with plain binary pointers (and matching full and almost-full/empty logic). It must fail.
MR = -P tb_async_fifo.WH=11 -P tb_async_fifo.RH=3
mutant: | $(B)
	@sed -e 's/(wbin_next >> 1) ^ wbin_next/wbin_next/' -e 's/(rbin_next >> 1) ^ rbin_next/rbin_next/' \
	  -e 's/{~wq2_rptr\[ADDR_WIDTH:ADDR_WIDTH-1\], wq2_rptr\[ADDR_WIDTH-2:0\]}/{~wq2_rptr[ADDR_WIDTH], wq2_rptr[ADDR_WIDTH-1:0]}/' \
	  -e 's/bin\[i\] = ^(gray >> i)/bin[i] = gray[i]/' \
	  async_fifo.v > $(B)/binary_ptr.v
	@test `diff async_fifo.v $(B)/binary_ptr.v | grep -c '^>'` -eq 4
	@$(IV) $(MR) -o $(B)/mut_plain tb_async_fifo.v $(B)/binary_ptr.v
	@$(IV) $(MR) -DCDC_SIM -o $(B)/mut_cdc tb_async_fifo.v $(B)/binary_ptr.v
	@echo "binary pointers, ordinary simulation: `vvp -n $(B)/mut_plain | grep -E '^(PASS|FAIL)'`"
	@vvp -n $(B)/mut_cdc > $(B)/mut_cdc.log; echo "binary pointers, CDC_SIM:             `grep -E '^(PASS|FAIL)' $(B)/mut_cdc.log`"
	@grep -q '^FAIL' $(B)/mut_cdc.log && echo "mutant caught: OK"

formal:
	@cd formal && sby -f async_fifo.sby > sby.log 2>&1; s=$$?; grep -E 'DONE|failed assertion|unreached|ERROR' sby.log; exit $$s

wave: | $(B)
	$(IV) -P tb_async_fifo.CYCLES=200 -o $(B)/wave tb_async_fifo.v async_fifo.v
	vvp -n $(B)/wave +dump

clean:
	rm -rf $(B) wave.vcd formal/sby.log formal/async_fifo_*/
