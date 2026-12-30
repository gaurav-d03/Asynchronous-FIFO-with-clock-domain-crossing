// async_fifo with one shared reset.
//
// The core async_fifo has a reset per clock domain. Resetting only one side leaves the two
// pointers out of step, which loses or repeats data. This wrapper takes a single active-low
// asynchronous reset and gives each domain its own copy that asserts immediately and
// releases synchronously to that domain's clock.
//
// wfull and walmost_full are held high during reset so a writer cannot think a word was accepted when it was not.

module async_fifo_common_rst #(
    parameter DATA_WIDTH         = 8,
    parameter ADDR_WIDTH         = 4,
    parameter ALMOST_FULL_SPACE  = 2,
    parameter ALMOST_EMPTY_WORDS = 2
) (
    input  wire                  rst_n,   // asynchronous, active low, resets both sides
    input  wire                  wclk,
    input  wire                  winc,
    input  wire [DATA_WIDTH-1:0] wdata,
    output wire                  wfull,
    output wire                  walmost_full,
    input  wire                  rclk,
    input  wire                  rinc,
    output wire [DATA_WIDTH-1:0] rdata,
    output wire                  rempty,
    output wire                  ralmost_empty
);
    wire wrst_n, rrst_n, wfull_core, walmost_full_core;

    rst_sync u_wrst (.clk(wclk), .arst_n(rst_n), .rst_n(wrst_n));
    rst_sync u_rrst (.clk(rclk), .arst_n(rst_n), .rst_n(rrst_n));

    async_fifo #(
        .DATA_WIDTH(DATA_WIDTH), .ADDR_WIDTH(ADDR_WIDTH),
        .ALMOST_FULL_SPACE(ALMOST_FULL_SPACE), .ALMOST_EMPTY_WORDS(ALMOST_EMPTY_WORDS)
    ) u_fifo (
        .wclk(wclk), .wrst_n(wrst_n), .winc(winc), .wdata(wdata), .wfull(wfull_core),
        .walmost_full(walmost_full_core),
        .rclk(rclk), .rrst_n(rrst_n), .rinc(rinc), .rdata(rdata), .rempty(rempty),
        .ralmost_empty(ralmost_empty));

    assign wfull        = wfull_core        | ~wrst_n;
    assign walmost_full = walmost_full_core | ~wrst_n;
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
