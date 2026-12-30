// Formal proof harness for async_fifo (SymbiYosys, see async_fifo.sby).
//
// The solver controls everything: both clocks (any frequency, phase or irregular pattern),
// both resets, the requests and the data. The proof is by induction, so it holds for runs of
// any length, not just the first few cycles.
//
// Not covered: metastability inside the first synchronizer flop and routing skew. Those are
// handled by the 2-FF synchronizers, async_fifo.xdc and the CDC_SIM stress test.

module async_fifo_formal #(
    parameter DATA_WIDTH = 4,
    parameter ADDR_WIDTH = 2,
    parameter ALMOST_FULL_SPACE  = 1,
    parameter ALMOST_EMPTY_WORDS = 1
) (
    input wire                  wclk, wrst_n, winc,
    input wire [DATA_WIDTH-1:0] wdata,
    input wire                  rclk, rrst_n, rinc
);
    localparam            PW    = ADDR_WIDTH + 1;       // pointer width
    localparam [PW-1:0]   DEPTH = 1 << ADDR_WIDTH;

    wire                  wfull, rempty, walmost_full, ralmost_empty;
    wire [DATA_WIDTH-1:0] rdata;

    async_fifo #(
        .DATA_WIDTH(DATA_WIDTH), .ADDR_WIDTH(ADDR_WIDTH),
        .ALMOST_FULL_SPACE(ALMOST_FULL_SPACE), .ALMOST_EMPTY_WORDS(ALMOST_EMPTY_WORDS)
    ) dut (
        .walmost_full(walmost_full), .ralmost_empty(ralmost_empty),
        .wclk(wclk), .wrst_n(wrst_n), .winc(winc), .wdata(wdata), .wfull(wfull),
        .rclk(rclk), .rrst_n(rrst_n), .rinc(rinc), .rdata(rdata), .rempty(rempty));

    // ---------------- view into the design ----------------
    // Yosys joins these wires to the signals of the same name inside the DUT when it flattens.
    (* hierconn *) wire [PW-1:0] \dut.wptr ;
    (* hierconn *) wire [PW-1:0] \dut.rptr ;
    (* hierconn *) wire [PW-1:0] \dut.u_wptr_full.wbin ;
    (* hierconn *) wire [PW-1:0] \dut.u_rptr_empty.rbin ;
    (* hierconn *) wire [PW-1:0] \dut.u_sync_w2r.ff1 ;
    (* hierconn *) wire [PW-1:0] \dut.u_sync_w2r.ff2 ;
    (* hierconn *) wire [PW-1:0] \dut.u_sync_r2w.ff1 ;
    (* hierconn *) wire [PW-1:0] \dut.u_sync_r2w.ff2 ;
    (* hierconn *) wire [ADDR_WIDTH-1:0] \dut.u_mem.f_addr ;   // any fixed address, solver's choice
    (* hierconn *) wire [DATA_WIDTH-1:0] \dut.u_mem.f_word ;   // memory content at that address

    function [PW-1:0] bin2gray(input [PW-1:0] b);
        bin2gray = (b >> 1) ^ b;
    endfunction
    function [PW-1:0] gray2bin(input [PW-1:0] g);
        integer i;
        for (i = 0; i < PW; i = i + 1) gray2bin[i] = ^(g >> i);
    endfunction

    // ---------------- assumptions about the outside world ----------------
    reg past_valid = 0;
    always @($global_clock) past_valid <= 1;

    always @(*) if (!past_valid) assume (!wrst_n && !rrst_n);   // starts in reset

    // Resets are asserted together (they may be released at different times).
    // async_fifo_common_rst guarantees this; see async_fifo_common_rst_formal.sv.
    reg wrst_q = 0, rrst_q = 0;                                  // value one step ago
    always @($global_clock) begin wrst_q <= wrst_n; rrst_q <= rrst_n; end
    always @(*) begin
        if (wrst_q && !wrst_n) assume (!rrst_n);
        if (rrst_q && !rrst_n) assume (!wrst_n);
    end

    // ---------------- reference model: count accepted writes and reads ----------------
    reg [PW-1:0] written, taken;
    always @(posedge wclk or negedge wrst_n)
        if (!wrst_n)             written <= 0;
        else if (winc && !wfull) written <= written + 1'b1;
    always @(posedge rclk or negedge rrst_n)
        if (!rrst_n)              taken <= 0;
        else if (rinc && !rempty) taken <= taken + 1'b1;

    wire [PW-1:0] level = written - taken;                      // true number of words stored

    // Follow one word, chosen freely by the solver, from the write port to the read port.
    // Proving it for an arbitrary word proves it for every word.
    (* anyconst *) reg f_lap;
    wire [PW-1:0]        f_index = {f_lap, \dut.u_mem.f_addr };
    reg [DATA_WIDTH-1:0] f_data;
    always @(posedge wclk) if (winc && !wfull && written == f_index) f_data <= wdata;
    wire [PW-1:0] f_ahead  = f_index - taken;
    wire          f_stored = f_ahead < level;                   // the word is in the FIFO now

    // ---------------- what we want to know ----------------
    always @(*) begin
        p_no_overflow:   assert (level <= DEPTH);
        p_full:          assert (level != DEPTH || wfull);      // full is never missed
        p_empty:         assert (level != 0     || rempty);     // empty is never missed
        p_almost_full:   assert (level < DEPTH - ALMOST_FULL_SPACE || walmost_full);  // never a late warning
        p_almost_empty:  assert (level > ALMOST_EMPTY_WORDS || ralmost_empty);
        p_data_in_order: assert (!(f_stored && taken == f_index && !rempty) || rdata == f_data);
    end

    // Only one bit of each pointer changes at a time, so it is safe to synchronize
    always @($global_clock) if (past_valid) begin
        if (wrst_n && $past(wrst_n)) p_wptr_gray: assert ($onehot0(\dut.wptr ^ $past(\dut.wptr )));
        if (rrst_n && $past(rrst_n)) p_rptr_gray: assert ($onehot0(\dut.rptr ^ $past(\dut.rptr )));
    end

    // ---------------- supporting invariants (these make the induction work) ----------------
    // Each synchronizer stage holds an older value of the pointer. "Lag" is how far behind it is.
    wire [PW-1:0] s1 = gray2bin(\dut.u_sync_w2r.ff1 ), s2 = gray2bin(\dut.u_sync_w2r.ff2 );
    wire [PW-1:0] t1 = gray2bin(\dut.u_sync_r2w.ff1 ), t2 = gray2bin(\dut.u_sync_r2w.ff2 );
    wire [PW-1:0] s1_lag = written - s1, s2_lag = written - s2;
    wire [PW-1:0] t1_lag = written - t1, t2_lag = written - t2;

    always @(*) begin
        i_wbin: assert (\dut.u_wptr_full.wbin  == written && \dut.wptr == bin2gray(written));
        i_rbin: assert (\dut.u_rptr_empty.rbin == taken   && \dut.rptr == bin2gray(taken));
        i_w2r:  assert (s1_lag <= s2_lag && s2_lag <= level);                   // reader's view of writes
        i_r2w:  assert (level <= t1_lag && t1_lag <= t2_lag && t2_lag <= DEPTH); // writer's view of reads
        i_full:  assert (wfull  || t2_lag != DEPTH);
        i_empty: assert (rempty || s2 != taken);
        i_afull:  assert (walmost_full  || t2_lag < DEPTH - ALMOST_FULL_SPACE);
        i_aempty: assert (ralmost_empty || level - s2_lag > ALMOST_EMPTY_WORDS);
        i_mem:   assert (!f_stored || \dut.u_mem.f_word == f_data);
    end

    // ---------------- reachability: the proof is not passing because nothing happens ----------------
    reg was_full = 0, had_data = 0, lost_data = 0;
    always @($global_clock) begin
        had_data <= (level != 0);                               // value one step ago
        if (wrst_q && !wrst_n && had_data) lost_data <= 1;
    end
    always @($global_clock) if (!wrst_n) was_full <= 0; else if (level == DEPTH) was_full <= 1;
    always @(*) if (wrst_n && rrst_n) begin
        c_reset_midway:  cover (lost_data && level == DEPTH);  // reset while holding data, then refilled
        c_full:          cover (level == DEPTH && wfull);
        c_no_warnings:   cover (was_full && !walmost_full && !ralmost_empty);
        c_drained:       cover (was_full && level == 0 && rempty);
        c_full_is_late:  cover (was_full && wfull && level < DEPTH);
        c_word_read:     cover (was_full && f_stored && taken == f_index && !rempty && rdata == {DATA_WIDTH{1'b1}});
    end
endmodule
