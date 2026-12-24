// async_fifo with one shared reset.
//
// The core async_fifo has a reset per clock domain. Resetting only one side leaves the two
// pointers out of step, which loses or repeats data. This wrapper takes a single active-low
// asynchronous reset and gives each domain its own copy that asserts immediately and
// releases synchronously to that domain's clock.
//
// wfull is held high during reset so a writer cannot think a word was accepted when it was not.

module async_fifo_common_rst #(
    parameter DATA_WIDTH = 8,
    parameter ADDR_WIDTH = 4
) (
    input  wire                  rst_n,   // asynchronous, active low, resets both sides
    input  wire                  wclk,
    input  wire                  winc,
    input  wire [DATA_WIDTH-1:0] wdata,
    output wire                  wfull,
    input  wire                  rclk,
    input  wire                  rinc,
    output wire [DATA_WIDTH-1:0] rdata,
    output wire                  rempty
);
    wire wrst_n, rrst_n, wfull_core;

    rst_sync u_wrst (.clk(wclk), .arst_n(rst_n), .rst_n(wrst_n));
    rst_sync u_rrst (.clk(rclk), .arst_n(rst_n), .rst_n(rrst_n));

    async_fifo #(.DATA_WIDTH(DATA_WIDTH), .ADDR_WIDTH(ADDR_WIDTH)) u_fifo (
        .wclk(wclk), .wrst_n(wrst_n), .winc(winc), .wdata(wdata), .wfull(wfull_core),
        .rclk(rclk), .rrst_n(rrst_n), .rinc(rinc), .rdata(rdata), .rempty(rempty));

    assign wfull = wfull_core | ~wrst_n;
endmodule


// Reset synchronizer: asynchronous assert, synchronous release
module rst_sync (
    input  wire clk,
    input  wire arst_n,
    output wire rst_n
);
    (* ASYNC_REG = "TRUE" *) reg ff1, ff2;
    always @(posedge clk or negedge arst_n)
        if (!arst_n) {ff2, ff1} <= 2'b00;
        else         {ff2, ff1} <= {ff1, 1'b1};
    assign rst_n = ff2;
endmodule
