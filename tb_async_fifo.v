`timescale 1ns/1ps
// Self-checking testbench: scoreboard (data order/integrity), overflow/underflow checks,
// randomized traffic in several phases, full/empty hit counters, and a step through every fill
// level that checks the almost-full/almost-empty thresholds exactly.
// Override clock ratio with: -P tb_async_fifo.WH=<half-period> -P tb_async_fifo.RH=<half-period>
module tb_async_fifo;
    parameter DW     = 8;      // 1 to 128
    parameter AW     = 4;      // 2 to 10 (scoreboard holds 1024 words)
    parameter AF     = 2;      // ALMOST_FULL_SPACE
    parameter AE     = 2;      // ALMOST_EMPTY_WORDS
    parameter WH     = 5;      // wclk half period (ns)
    parameter RH     = 7;      // rclk half period (ns)
    parameter CYCLES = 20000;  // wclk cycles per phase
    localparam DEPTH = 1 << AW;

    reg  wclk = 0, rclk = 0, wrst_n = 0, rrst_n = 0, winc = 0, rinc = 0;
    reg  [DW-1:0] wdata = 0;
    wire wfull, rempty, walmost_full, ralmost_empty;
    wire [DW-1:0] rdata;

    async_fifo #(.DATA_WIDTH(DW), .ADDR_WIDTH(AW), .ALMOST_FULL_SPACE(AF), .ALMOST_EMPTY_WORDS(AE)) dut (
        .walmost_full(walmost_full), .ralmost_empty(ralmost_empty),
        .wclk(wclk), .wrst_n(wrst_n), .winc(winc), .wdata(wdata), .wfull(wfull),
        .rclk(rclk), .rrst_n(rrst_n), .rinc(rinc), .rdata(rdata), .rempty(rempty));

    always #WH wclk = ~wclk;
    initial begin #3; forever #RH rclk = ~rclk; end   // offset so edges are not aligned

`ifdef CDC_SIM
    // worst skew gray code must tolerate: just under one source clock period
    initial begin
        dut.u_sync_w2r.skew_ns = 2*WH - 1;
        dut.u_sync_r2w.skew_ns = 2*RH - 1;
    end
`endif

    // ---------------- random stimulus ----------------
    integer wprob = 50, rprob = 50;   // percent chance of requesting a write / read per cycle

    reg step_mode = 0;                // random traffic off, the test sequence drives winc / rinc

    always @(posedge wclk) if (wrst_n && !step_mode) begin
        winc  <= (($random & 32'h7fffffff) % 100) < wprob;
        if (DW <= 32) wdata <= $random;
        else          wdata <= {$random, $random, $random, $random};   // up to 128 bits
    end
    always @(posedge rclk) if (rrst_n && !step_mode)
        rinc  <= (($random & 32'h7fffffff) % 100) < rprob;

    // ---------------- scoreboard / checkers ----------------
    reg [DW-1:0] sb [0:1023];
    integer wr_cnt = 0, rd_cnt = 0, errors = 0;
    integer full_cyc = 0, empty_cyc = 0, full_rise = 0, empty_rise = 0;
    integer afull_rise = 0, aempty_rise = 0, level;
    reg wfull_q = 0, rempty_q = 1, afull_q = 0, aempty_q = 1;

    always @(posedge wclk) if (wrst_n) begin
        // a late warning is an error; a late release is not
        if (wr_cnt - rd_cnt >= DEPTH - AF && !walmost_full) begin
            errors = errors + 1;
            $display("[%0t] ERROR walmost_full low with %0d slots free", $time, DEPTH - (wr_cnt - rd_cnt));
        end
        if (walmost_full && !afull_q) afull_rise = afull_rise + 1;
        afull_q <= walmost_full;
        if (winc && !wfull) begin
            if (wr_cnt - rd_cnt >= DEPTH) begin
                errors = errors + 1;
                $display("[%0t] ERROR overflow: write accepted while FIFO truly full", $time);
            end
            sb[wr_cnt % 1024] = wdata;
            wr_cnt = wr_cnt + 1;
        end
        if (wfull) full_cyc = full_cyc + 1;
        if (wfull && !wfull_q) full_rise = full_rise + 1;
        wfull_q <= wfull;
    end

    always @(posedge rclk) if (rrst_n) begin
        if (wr_cnt - rd_cnt <= AE && !ralmost_empty) begin
            errors = errors + 1;
            $display("[%0t] ERROR ralmost_empty low with %0d words left", $time, wr_cnt - rd_cnt);
        end
        if (ralmost_empty && !aempty_q) aempty_rise = aempty_rise + 1;
        aempty_q <= ralmost_empty;
        if (rinc && !rempty) begin
            if (rd_cnt >= wr_cnt) begin
                errors = errors + 1;
                $display("[%0t] ERROR underflow: read accepted while FIFO truly empty", $time);
            end else if (rdata !== sb[rd_cnt % 1024]) begin
                errors = errors + 1;
                $display("[%0t] ERROR data mismatch #%0d: got %h expected %h",
                         $time, rd_cnt, rdata, sb[rd_cnt % 1024]);
            end
            rd_cnt = rd_cnt + 1;
        end
        if (rempty) empty_cyc = empty_cyc + 1;
        if (rempty && !rempty_q) empty_rise = empty_rise + 1;
        rempty_q <= rempty;
    end

    // ---------------- test sequence ----------------
    task run_phase(input [8*12-1:0] name, input integer wp, input integer rp);
        begin
            wprob = wp; rprob = rp;
            $display("  phase %-12s wprob=%0d%% rprob=%0d%%", name, wp, rp);
            repeat (CYCLES) @(posedge wclk);
        end
    endtask

    // let both synchronizers catch up, then every flag must match the true level exactly
    task check_level(input integer n);
        begin
            repeat (6) @(posedge rclk);
            repeat (6) @(posedge wclk);
            #1;
            if (wr_cnt - rd_cnt != n || wfull != (n == DEPTH) || rempty != (n == 0) ||
                walmost_full != (DEPTH - n <= AF) || ralmost_empty != (n <= AE)) begin
                errors = errors + 1;
                $display("ERROR step test at level %0d: stored=%0d wfull=%b walmost_full=%b ralmost_empty=%b rempty=%b",
                         n, wr_cnt - rd_cnt, wfull, walmost_full, ralmost_empty, rempty);
            end
        end
    endtask

    initial begin
        if ($test$plusargs("dump")) begin
            $dumpfile("wave.vcd");
            $dumpvars(0, tb_async_fifo);
        end
        $display("async_fifo test: DW=%0d DEPTH=%0d wclk=%0d ns rclk=%0d ns", DW, DEPTH, 2*WH, 2*RH);

        #50;
        @(posedge wclk); #1 wrst_n = 1;
        @(posedge rclk); #1 rrst_n = 1;

        run_phase("balanced",    50,  50);
        run_phase("write-heavy", 90,  20);
        run_phase("read-heavy",  20,  90);
        run_phase("back-to-back", 100, 100);
        run_phase("bursty-fill", 100,   5);
        run_phase("bursty-drain",  5, 100);

        // drain
        wprob = 0; rprob = 100;
        repeat (DEPTH + 200) @(posedge rclk);
        repeat (20)  @(posedge wclk);

        if (rd_cnt !== wr_cnt) begin
            errors = errors + 1;
            $display("ERROR: %0d written but %0d read after drain", wr_cnt, rd_cnt);
        end
        if (!rempty) begin errors = errors + 1; $display("ERROR: rempty not asserted after drain"); end
        if (wfull)   begin errors = errors + 1; $display("ERROR: wfull still asserted after drain"); end
        if (full_rise == 0 || empty_rise == 0) begin
            errors = errors + 1; $display("ERROR: full/empty never exercised");
        end

        if (afull_rise == 0 || aempty_rise == 0) begin
            errors = errors + 1; $display("ERROR: almost-full/almost-empty never exercised");
        end
        $display("  almost_full_events=%0d almost_empty_events=%0d", afull_rise, aempty_rise);
        $display("  writes=%0d reads=%0d full_events=%0d empty_events=%0d errors=%0d",
                 wr_cnt, rd_cnt, full_rise, empty_rise, errors);

        // step through every level, up to full and back down to empty
        step_mode = 1; winc = 0; rinc = 0;
        check_level(0);
        for (level = 1; level <= DEPTH; level = level + 1) begin
            @(posedge wclk); winc <= 1; wdata <= $random;
            @(posedge wclk); winc <= 0;
            check_level(level);
        end
        for (level = DEPTH - 1; level >= 0; level = level - 1) begin
            @(posedge rclk); rinc <= 1;
            @(posedge rclk); rinc <= 0;
            check_level(level);
        end
        $display("  step test: levels 0 to %0d checked, almost_full_space=%0d almost_empty_words=%0d, total errors %0d",
                 DEPTH, AF, AE, errors);
        if (errors == 0) $display("PASS"); else $display("FAIL");
        $finish;
    end

    initial begin   // watchdog
        #(CYCLES * 2 * WH * 20);
        $display("FAIL: timeout");
        $finish;
    end
endmodule
