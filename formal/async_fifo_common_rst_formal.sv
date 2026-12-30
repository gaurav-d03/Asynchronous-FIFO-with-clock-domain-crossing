// Formal proof harness for the shared-reset wrapper. The reset input is completely free.
// Proves what async_fifo_formal.sv assumes: both sides always enter reset together.

module async_fifo_common_rst_formal (
    input wire       rst_n, wclk, winc, rclk, rinc,
    input wire [3:0] wdata
);
    wire       wfull, rempty, walmost_full, ralmost_empty;
    wire [3:0] rdata;

    async_fifo_common_rst #(.DATA_WIDTH(4), .ADDR_WIDTH(2)) dut (
        .walmost_full(walmost_full), .ralmost_empty(ralmost_empty),
        .rst_n(rst_n), .wclk(wclk), .winc(winc), .wdata(wdata), .wfull(wfull),
        .rclk(rclk), .rinc(rinc), .rdata(rdata), .rempty(rempty));

    (* hierconn *) wire \dut.wrst_n ;
    (* hierconn *) wire \dut.rrst_n ;
    (* hierconn *) wire \dut.u_wrst.ff1 ;
    (* hierconn *) wire \dut.u_rrst.ff1 ;

    reg past_valid = 0;
    always @($global_clock) past_valid <= 1;
    always @(*) if (!past_valid) assume (!rst_n);

    reg wrst_q = 0, rrst_q = 0;                         // value one step ago
    always @($global_clock) begin wrst_q <= \dut.wrst_n ; rrst_q <= \dut.rrst_n ; end
    always @(*) begin
        if (wrst_q && !\dut.wrst_n ) p_together_w: assert (!\dut.rrst_n );
        if (rrst_q && !\dut.rrst_n ) p_together_r: assert (!\dut.wrst_n );
        // helper for the induction: the second flop is never set before the first
        i_order: assert ((!\dut.wrst_n || \dut.u_wrst.ff1 ) && (!\dut.rrst_n || \dut.u_rrst.ff1 ));
        p_reset_now: assert (rst_n || (!\dut.wrst_n && !\dut.rrst_n ));
        p_blocked_w: assert (\dut.wrst_n || wfull);     // no write is accepted during reset
        p_blocked_r: assert (\dut.rrst_n || rempty);    // no read is accepted during reset
        p_warn_w:    assert (\dut.wrst_n || walmost_full);
        p_warn_r:    assert (\dut.rrst_n || ralmost_empty);
        c_released:  cover (\dut.wrst_n && \dut.rrst_n && !wfull);
    end
endmodule
