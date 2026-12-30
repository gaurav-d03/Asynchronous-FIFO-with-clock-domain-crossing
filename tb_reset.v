`timescale 1ns/1ps
// Reset-during-traffic test for async_fifo_common_rst.
// Hits the FIFO with resets of random length at random times while both sides are busy, then
// checks that it empties at once and that no word is lost, repeated or stale afterwards.
module tb_reset;
    parameter DW     = 8;
    parameter AW     = 4;
    parameter AF     = 2;     // ALMOST_FULL_SPACE
    parameter AE     = 2;     // ALMOST_EMPTY_WORDS
    parameter WH     = 5;     // wclk half period (ns)
    parameter RH     = 7;     // rclk half period (ns)
    parameter RESETS = 500;
    localparam DEPTH = 1 << AW;

    reg  wclk = 0, rclk = 0, rst_n = 0, winc = 0, rinc = 0;
    reg  [DW-1:0] wdata = 0;
    wire wfull, rempty, walmost_full, ralmost_empty;
    wire [DW-1:0] rdata;

    async_fifo_common_rst #(.DATA_WIDTH(DW), .ADDR_WIDTH(AW), .ALMOST_FULL_SPACE(AF), .ALMOST_EMPTY_WORDS(AE)) dut (
        .walmost_full(walmost_full), .ralmost_empty(ralmost_empty),
        .rst_n(rst_n), .wclk(wclk), .winc(winc), .wdata(wdata), .wfull(wfull),
        .rclk(rclk), .rinc(rinc), .rdata(rdata), .rempty(rempty));

    always #WH wclk = ~wclk;
    initial begin #3; forever #RH rclk = ~rclk; end

`ifdef CDC_SIM
    // Skew up to the limit async_fifo.xdc allows: the shorter of the two clock periods.
    // (More than that is unsafe here: a short reset could end on the fast side while old
    // pointer bits from the slow side are still arriving.)
    parameter SKEW = (WH < RH ? 2*WH : 2*RH) - 1;
    initial begin
        dut.u_fifo.u_sync_w2r.skew_ns = SKEW;
        dut.u_fifo.u_sync_r2w.skew_ns = SKEW;
    end
`endif

    integer wprob = 60, rprob = 50;
    always @(posedge wclk) begin
        winc  <= (($random & 32'h7fffffff) % 100) < wprob;
        if (DW <= 32) wdata <= $random;
        else          wdata <= {$random, $random, $random, $random};   // up to 128 bits
    end
    always @(posedge rclk) rinc <= (($random & 32'h7fffffff) % 100) < rprob;

    // scoreboard: a reset throws away everything in flight
    reg [DW-1:0] sb [0:1023];
    integer wr_cnt = 0, rd_cnt = 0, errors = 0, words = 0, dropped = 0, i;

    // The warning checks come first: they compare the flags with the counts before this edge.
    // They begin after the power-up reset. Verilator starts registers at 0 and, with no falling
    // edge at time zero, applies that first reset only at the first clock edge.
    reg started = 0;
    always @(posedge wclk) begin
        if (started && wr_cnt - rd_cnt >= DEPTH - AF && !walmost_full) begin
            errors = errors + 1; $display("[%0t] ERROR walmost_full late", $time);
        end
        if (winc && !wfull) begin
            if (wr_cnt - rd_cnt >= DEPTH) begin
                errors = errors + 1; $display("[%0t] ERROR overflow", $time);
            end
            sb[wr_cnt % 1024] = wdata;
            wr_cnt = wr_cnt + 1;
        end
    end
    always @(posedge rclk) begin
        if (started && wr_cnt - rd_cnt <= AE && !ralmost_empty) begin
            errors = errors + 1; $display("[%0t] ERROR ralmost_empty late", $time);
        end
        if (rinc && !rempty) begin
            if (rd_cnt >= wr_cnt) begin
                errors = errors + 1; $display("[%0t] ERROR read of a word never written", $time);
            end else if (rdata !== sb[rd_cnt % 1024]) begin
                errors = errors + 1;
                $display("[%0t] ERROR got %h expected %h", $time, rdata, sb[rd_cnt % 1024]);
            end
            rd_cnt = rd_cnt + 1;
            words  = words + 1;
        end
    end

    initial begin
        $display("reset test: DW=%0d DEPTH=%0d wclk=%0d ns rclk=%0d ns, %0d resets", DW, DEPTH, 2*WH, 2*RH, RESETS);
        #50.5 rst_n = 1; started = 1;
        for (i = 0; i < RESETS; i = i + 1) begin
            rprob = (i % 2) ? 90 : 20;                       // alternate nearly empty / nearly full
            #(200 + ($random & 32'h7fffffff) % 2000);        // stays off the clock edges (x.5 ns)
            rst_n = 0;
            dropped = dropped + (wr_cnt - rd_cnt);
            wr_cnt = 0; rd_cnt = 0;
            #0.2 if (!rempty || !wfull || !ralmost_empty || !walmost_full) begin
                errors = errors + 1; $display("[%0t] ERROR flags wrong in reset", $time);
            end
            #(0.8 + ($random & 32'h7fffffff) % 60) rst_n = 1; // 1 ns to 60 ns pulses
        end
        // drain and confirm everything written since the last reset comes out
        #500 wprob = 0; rprob = 100;
        repeat (DEPTH + 200) @(posedge rclk);
        repeat (20)  @(posedge wclk);
        if (rd_cnt !== wr_cnt || !rempty || wfull || !ralmost_empty || walmost_full) begin
            errors = errors + 1;
            $display("ERROR after drain: written=%0d read=%0d rempty=%b wfull=%b ralmost_empty=%b walmost_full=%b",
                     wr_cnt, rd_cnt, rempty, wfull, ralmost_empty, walmost_full);
        end
        if (dropped == 0) begin errors = errors + 1; $display("ERROR: no reset hit a non-empty FIFO"); end
        $display("  resets=%0d words_checked=%0d words_flushed_by_reset=%0d errors=%0d", RESETS, words, dropped, errors);
        if (errors == 0) $display("PASS"); else $display("FAIL");
        $finish;
    end
endmodule
