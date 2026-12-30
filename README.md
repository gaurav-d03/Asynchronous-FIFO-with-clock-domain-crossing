# Asynchronous-FIFO-with-clock-domain-crossing

[![tests](https://github.com/gaurav-d03/Asynchronous-FIFO-with-clock-domain-crossing/actions/workflows/tests.yml/badge.svg)](https://github.com/gaurav-d03/Asynchronous-FIFO-with-clock-domain-crossing/actions/workflows/tests.yml)

Parameterized dual-clock FIFO in Verilog-2005. Gray-coded pointers and 2-FF synchronizers carry the read and write pointers between two independent clock domains. A self-checking randomized testbench verifies it across four clock ratios.

Built by Gaurav Dhameliya.

## Architecture

```
 wclk domain                                    rclk domain
 +--------------+  wptr (gray) --> [2FF] -->  +---------------+
 |  wptr_full   |                              |  rptr_empty   |
 |  (wfull)     | <-- [2FF] <-- rptr (gray)   |  (rempty)     |
 +------+-------+                              +-------+-------+
        | waddr, wen                                   | raddr
        +----------------> [ fifo_mem ] <--------------+
                                |
                              rdata
```


- Pointers are `ADDR_WIDTH+1` bits. The extra MSB tells full apart from empty.
- **Full:** the next gray write pointer equals the synchronized read pointer with its top two bits inverted.
- **Empty:** the next gray read pointer equals the synchronized write pointer.
- Both flags are registered and conservative: they assert on time and deassert a few cycles late. `wfull` may still be high just after space is freed, but it is never low when the FIFO is full (and likewise for `rempty`), so the FIFO cannot overflow or underflow.
- Only gray-coded pointers cross between domains, so at most one bit changes per sample.
- **Almost full / almost empty:** each side converts the synchronized gray pointer back to binary and subtracts to get the fill level. The flags follow the same rule: never late to warn, a few cycles late to clear. While `walmost_full` is low, at least `ALMOST_FULL_SPACE + 1` more writes are guaranteed to fit, so a writer that needs a few cycles to stop can stop in time.
- `wrst_n` and `rrst_n` must be asserted together. Resetting one side alone puts the pointers out of step and corrupts the data. `async_fifo_common_rst` takes a single reset and handles this safely.
- Read data is combinational from the memory (first-word fall-through): `rdata` is valid whenever `rempty == 0`.

## Schematic

Generated before `walmost_full` and `ralmost_empty` were added.

<img width="1883" height="931" alt="image" src="https://github.com/user-attachments/assets/dbd1c095-dd25-4631-a488-4a0f1d37998e" />



### Parameters

| Parameter | Default | Meaning |
|---|---|---|
| `DATA_WIDTH` | 8 | Width of each word |
| `ADDR_WIDTH` | 4 | Depth = 2^ADDR_WIDTH (16 words). Minimum 2 |
| `ALMOST_FULL_SPACE` | 2 | `walmost_full` is high when at most this many slots are free (1 to depth - 1) |
| `ALMOST_EMPTY_WORDS` | 2 | `ralmost_empty` is high when at most this many words are left (1 to depth - 1) |

Unsupported values stop the build with an error that names the parameter, for example `ERROR_async_fifo_ADDR_WIDTH_must_be_at_least_2`.

### Ports

| Port | Dir | Domain | Description |
|---|---|---|---|
| `wclk`, `wrst_n` | in | write | Write clock, active-low async reset |
| `winc`, `wdata` | in | write | Write request and data |
| `wfull` | out | write | FIFO full |
| `walmost_full` | out | write | Early warning that the FIFO is nearly full |
| `rclk`, `rrst_n` | in | read | Read clock, active-low async reset |
| `rinc` | in | read | Read request |
| `rdata`, `rempty` | out | read | Read data and FIFO empty |
| `ralmost_empty` | out | read | Early warning that the FIFO is nearly empty |

The two early-warning outputs can be left unconnected; synthesis then removes their logic.

## Files

| File | Purpose |
|---|---|
| `async_fifo.v` | RTL: top, `sync_2ff`, `fifo_mem`, `gray2bin`, `wptr_full`, `rptr_empty` |
| `async_fifo_common_rst.v` | Wrapper with one shared reset, released synchronously in each domain |
| `async_fifo.xdc` | Vivado timing constraints for the clock crossings |
| `tb_async_fifo.v` | Self-checking randomized testbench (scoreboard, overflow and underflow checks) |
| `tb_reset.v` | Self-checking test that resets the FIFO at random times during traffic |
| `async_fifo_sva.sv` | SystemVerilog assertions and cover points (bound onto the DUT) |
| `formal/` | Formal proof of the FIFO and the reset wrapper (SymbiYosys) |
| `Makefile` | Runs every test and the formal proof |
| `.github/workflows/tests.yml` | Runs all of it on GitHub for every push |

## Verification

The testbench drives random write and read traffic in six phases per run, each phase lasting `CYCLES` write-clock cycles (default 20000):

| Phase | Write probability | Read probability |
|---|---|---|
| balanced | 50% | 50% |
| write-heavy | 90% | 20% |
| read-heavy | 20% | 90% |
| back-to-back | 100% | 100% |
| bursty-fill | 100% | 5% |
| bursty-drain | 5% | 100% |

After the last phase the testbench drains the FIFO and runs the final checks. It then fills the FIFO one word at a time and empties it again, checking all four flags exactly at every level.

**Checks**
- Every word read matches the scoreboard in order (data integrity and ordering).
- A write is never accepted while the FIFO is truly full (no overflow).
- A read is never accepted while the FIFO is truly empty (no underflow).
- Total reads equal total writes after the drain, `rempty` is high and `wfull` is low.
- `walmost_full` and `ralmost_empty` are never late, and switch at exactly the configured thresholds in the level-by-level test.
- Full, empty and both early warnings are all actually hit during the run.

The read clock starts 3 ns after the write clock, so the edges are never aligned.

### Results (Vivado behavioral simulation)

| wclk half-period | rclk half-period | Writes | Reads | Full events | Empty events | Errors |
|---|---|---|---|---|---|---|
| 5 ns | 7 ns | 30093 | 30093 | 11147 | 3598 | 0 |
| 7 ns | 5 ns | 41918 | 41918 | 5014 | 15632 | 0 |
| 11 ns | 3 ns | 53275 | 53275 | 4869 | 33940 | 0 |
| 3 ns | 11 ns | 14500 | 14500 | 9235 | 1342 | 0 |

**Total: 139,786 words written and read with 0 errors.** Every run printed `PASS`. Icarus Verilog gives the same results to within one count. (Counts are for the six random phases; the level-by-level test comes after them.)

### Clock-crossing stress test (`make cdc`)

Ordinary simulation moves every bit of a pointer at the same instant, so it cannot show why gray coding matters. With `CDC_SIM` defined, each changing pointer bit arrives after its own random delay, up to just under one source clock period.

| Design | Ordinary simulation | With random skew |
|---|---|---|
| Gray pointers (this design) | PASS | PASS, 0 errors at all four ratios |
| Plain binary pointers | PASS | FAIL |

`make mutant` repeats the binary-pointer experiment. This models routing skew, not analog metastability; the 2-FF synchronizers and `ASYNC_REG` address that.

### Reset during traffic (`make reset`)

500 resets per clock ratio, 1 to 60 ns long, at random times while both sides are active, with skew enabled. The FIFO empties at once and no word is lost, repeated or stale afterwards: 0 errors at all four ratios.

### Other sizes (`make sizes`)

The traffic and reset tests also run at seven other sizes, each at all four clock ratios with skew enabled (56 runs, 0 errors):

| Data width | 1 | 8 | 32 | 8 | 64 | 16 | 128 |
|---|---|---|---|---|---|---|---|
| Depth | 16 | 4 | 4 | 8 | 32 | 256 | 1024 |
| `ALMOST_FULL_SPACE` | 1 | 3 | 1 | 4 | 8 | 32 | 1023 |
| `ALMOST_EMPTY_WORDS` | 1 | 3 | 2 | 3 | 4 | 255 | 100 |

This catches bugs the default size hides. For example, hard-coding the synchronizers to 5 bits passes every test at depth 16 and fails at depths 32, 256 and 1024. `make badsize` checks that unsupported sizes and thresholds are refused.

### Formal proof (`make formal`)

Simulation checks the cases it happens to try. The proof in `formal/` covers every case: the solver chooses the clocks (any frequency, phase or irregular pattern), the reset timing, the requests and the data. It works by induction, so it holds for runs of any length. Proven at depths 4, 8 and 16:

- the FIFO never holds more words than its depth,
- `wfull` is always high when it is full, and `rempty` whenever it is empty,
- `walmost_full` and `ralmost_empty` are never late, for the thresholds tested (a different pair at each depth),
- every word comes out unchanged and in order (shown for one arbitrary word, which covers them all),
- each gray pointer changes by at most one bit at a time.

The FIFO proof assumes both sides enter reset together. A second proof shows that `async_fifo_common_rst` guarantees this for any reset input, and that nothing is written or read during reset. Cover checks confirm that full, drained and reset-while-holding-data are all reachable, so the proofs are not passing on an idle design.

Not covered by the proof: metastability inside the first synchronizer flop and routing skew. The 2-FF synchronizers, the timing constraints and `make cdc` address those.

### Clock domain crossing analysis

Vivado `report_cdc` on the implemented design (xc7a12ticsg325-1L):

| Direction | Endpoints | Safe | Unsafe | Unknown | No ASYNC_REG |
|---|---|---|---|---|---|
| wclk to rclk | 5 | 5 | 0 | 0 | 0 |
| rclk to wclk | 5 | 5 | 0 | 0 | 0 |

All ten pointer-bit crossings are recognized as 2-FF synchronizers. This report was generated with a `set_clock_groups -asynchronous` constraint, which is why it shows Warning severity. FIFO data crossing the domains is protected by the pointer protocol: the write side only overwrites locations the read side has released, and the read side only reads locations the write side has published.

### Timing constraints

`async_fifo.xdc` replaces `set_clock_groups -asynchronous`, which stops Vivado from timing the crossings at all. It uses `set_max_delay -datapath_only` to limit the delay between domains and `set_bus_skew` to keep the bits of each gray pointer together. **Not yet run in Vivado:** re-run implementation, `report_cdc`, `report_bus_skew` and `report_exceptions` with this file, then update the table above.

### SystemVerilog assertions

`async_fifo_sva.sv` checks that:
- the gray pointers change by at most one bit per clock,
- pointers hold still when a write is blocked by full or a read is blocked by empty,
- `walmost_full` is high whenever `wfull` is, and `ralmost_empty` whenever `rempty` is,
- reset state is correct (pointers zero, `wfull` and `walmost_full` low, `rempty` and `ralmost_empty` high),

and it covers the first full and first empty. It needs a SystemVerilog simulator (Vivado xsim, Questa, or Verilator). Results (Verilator 5.020): no assertion failed at any of the four clock ratios, in both the random-traffic and the reset tests.

## How to run

**Command line** (Icarus Verilog; `make sva` and `make check` also need Verilator 5 or later)

```
make          # four clock ratios, prints PASS or FAIL for each
make cdc      # same, with random skew on the clock crossings
make reset    # resets at random times during traffic
make sizes    # seven other FIFO sizes and thresholds at all four clock ratios
make badsize  # checks that unsupported sizes and thresholds are refused
make mutant   # checks that the tests catch a FIFO without gray coding
make sva      # runs the assertions
make check    # everything above
make formal   # formal proof (needs Yosys, SymbiYosys and Z3)
make wave     # short run that writes wave.vcd for GTKWave
```

**Vivado**

1. Create an RTL project and add `async_fifo.v` and `async_fifo_common_rst.v` under Design Sources, and `async_fifo.xdc` under Constraints (edit the clock periods at the top).
2. Add `tb_async_fifo.v` under Simulation Sources and set it as top.
3. Run Behavioral Simulation, then `run all` in the Tcl console.
4. To change the clock ratio, edit `WH` (write half-period) and `RH` (read half-period) in the testbench.

**Verilator (with assertions)**

```
verilator --binary --assert --timing -Wno-fatal async_fifo.v async_fifo_sva.sv tb_async_fifo.v --top-module tb_async_fifo
```

## Possible extensions

- Registered read output (block RAM friendly)
- Randomized clock ratios
