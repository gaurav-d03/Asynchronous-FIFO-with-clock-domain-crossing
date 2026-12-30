// Asynchronous FIFO (Cummings-style)
//  - Gray-coded pointers, 2-FF synchronizers across the clock domains
//  - Depth = 2**ADDR_WIDTH (ADDR_WIDTH >= 2)
//  - rdata is combinational from the memory: valid whenever rempty == 0 (first-word fall-through)
//  - wfull / rempty are conservative: they assert on time and deassert a few cycles late, so
//    wfull may be high when space has just been freed, but is never low when the FIFO is full
//  - walmost_full / ralmost_empty warn early, with adjustable thresholds, and follow the same
//    rule: never late to warn, a few cycles late to clear
//  - wrst_n and rrst_n must be asserted together. async_fifo_common_rst.v does this for you.
//  - Define CDC_SIM (simulation only) to add random per-bit skew to the crossings

`ifdef CDC_SIM
`timescale 1ns/1ps
`endif

module async_fifo #(
    parameter DATA_WIDTH         = 8,
    parameter ADDR_WIDTH         = 4,
    parameter ALMOST_FULL_SPACE  = 2,   // walmost_full  is high when at most this many slots are free
    parameter ALMOST_EMPTY_WORDS = 2    // ralmost_empty is high when at most this many words are left
) (
    // write domain
    input  wire                  wclk,
    input  wire                  wrst_n,
    input  wire                  winc,
    input  wire [DATA_WIDTH-1:0] wdata,
    output wire                  wfull,
    output wire                  walmost_full,
    // read domain
    input  wire                  rclk,
    input  wire                  rrst_n,
    input  wire                  rinc,
    output wire [DATA_WIDTH-1:0] rdata,
    output wire                  rempty,
    output wire                  ralmost_empty
);
    // Stop the build on sizes the design cannot support. Verilog-2005 has no elaboration-time
    // $error, so an invalid size instantiates a module that does not exist and whose name
    // explains the problem. (The full test inverts the top two pointer bits, so it needs
    // ADDR_WIDTH >= 2.)
    generate
        if (ADDR_WIDTH < 2) begin : g_bad_addr_width
            ERROR_async_fifo_ADDR_WIDTH_must_be_at_least_2 stop ();
        end
        if (DATA_WIDTH < 1) begin : g_bad_data_width
            ERROR_async_fifo_DATA_WIDTH_must_be_at_least_1 stop ();
        end
        if (ALMOST_FULL_SPACE < 1 || ALMOST_FULL_SPACE >= (1 << ADDR_WIDTH)) begin : g_bad_almost_full
            ERROR_async_fifo_ALMOST_FULL_SPACE_must_be_1_to_depth_minus_1 stop ();
        end
        if (ALMOST_EMPTY_WORDS < 1 || ALMOST_EMPTY_WORDS >= (1 << ADDR_WIDTH)) begin : g_bad_almost_empty
            ERROR_async_fifo_ALMOST_EMPTY_WORDS_must_be_1_to_depth_minus_1 stop ();
        end
    endgenerate

    wire [ADDR_WIDTH-1:0] waddr, raddr;
    wire [ADDR_WIDTH:0]   wptr, rptr;          // gray
    wire [ADDR_WIDTH:0]   wq2_rptr, rq2_wptr;  // synchronized gray

    sync_2ff #(.WIDTH(ADDR_WIDTH+1)) u_sync_r2w (
        .clk(wclk), .rst_n(wrst_n), .d(rptr), .q(wq2_rptr));

    sync_2ff #(.WIDTH(ADDR_WIDTH+1)) u_sync_w2r (
        .clk(rclk), .rst_n(rrst_n), .d(wptr), .q(rq2_wptr));

    fifo_mem #(.DATA_WIDTH(DATA_WIDTH), .ADDR_WIDTH(ADDR_WIDTH)) u_mem (
        .wclk(wclk), .wen(winc & ~wfull), .waddr(waddr), .wdata(wdata),
        .raddr(raddr), .rdata(rdata));

    wptr_full #(.ADDR_WIDTH(ADDR_WIDTH), .ALMOST_FULL_SPACE(ALMOST_FULL_SPACE)) u_wptr_full (
        .wclk(wclk), .wrst_n(wrst_n), .winc(winc), .wq2_rptr(wq2_rptr),
        .wfull(wfull), .walmost_full(walmost_full), .waddr(waddr), .wptr(wptr));

    rptr_empty #(.ADDR_WIDTH(ADDR_WIDTH), .ALMOST_EMPTY_WORDS(ALMOST_EMPTY_WORDS)) u_rptr_empty (
        .rclk(rclk), .rrst_n(rrst_n), .rinc(rinc), .rq2_wptr(rq2_wptr),
        .rempty(rempty), .ralmost_empty(ralmost_empty), .raddr(raddr), .rptr(rptr));
endmodule


// Two-flop synchronizer (async reset)
module sync_2ff #(parameter WIDTH = 5) (
    input  wire             clk,
    input  wire             rst_n,
    input  wire [WIDTH-1:0] d,
    output wire [WIDTH-1:0] q
);
    (* ASYNC_REG = "TRUE" *) reg [WIDTH-1:0] ff1, ff2;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) {ff2, ff1} <= {2*WIDTH{1'b0}};
`ifdef CDC_SIM
        else        {ff2, ff1} <= {ff1, d_wire};

    // Simulation model of routing skew: every changing bit arrives after its own random delay
    // of 0.5 to skew_ns-0.5 ns, so a sample can mix old and new bits. Gray code survives any
    // skew below one source clock period, because only one bit is ever in flight.
    // The testbench sets skew_ns.
    integer skew_ns = 1;
    reg [WIDTH-1:0] d_wire = 0;
    genvar i;
    generate for (i = 0; i < WIDTH; i = i + 1) begin : g_skew
        reg arrive = 0;   // toggles when a change reaches the receiver, which then sees the
                          // latest value (a reset can change a bit again while in flight)
        always @(d[i])   arrive   <= #((($random & 32'h7fffffff) % skew_ns) + 0.5) ~arrive;
        always @(arrive) d_wire[i] = d[i];
    end endgenerate
`else
        else        {ff2, ff1} <= {ff1, d};
`endif
    assign q = ff2;
endmodule


// Dual-port memory: write on wclk, combinational read
module fifo_mem #(
    parameter DATA_WIDTH = 8,
    parameter ADDR_WIDTH = 4
) (
    input  wire                  wclk,
    input  wire                  wen,
    input  wire [ADDR_WIDTH-1:0] waddr,
    input  wire [DATA_WIDTH-1:0] wdata,
    input  wire [ADDR_WIDTH-1:0] raddr,
    output wire [DATA_WIDTH-1:0] rdata
);
    reg [DATA_WIDTH-1:0] mem [0:(1<<ADDR_WIDTH)-1];
    assign rdata = mem[raddr];
    always @(posedge wclk)
        if (wen) mem[waddr] <= wdata;
`ifdef FORMAL
    // lets the proof in formal/ watch the word at one arbitrary address
    (* anyconst *) reg [ADDR_WIDTH-1:0] f_addr;
    wire [DATA_WIDTH-1:0] f_word = mem[f_addr];
`endif
endmodule


// Gray to binary
module gray2bin #(parameter WIDTH = 5) (
    input  wire [WIDTH-1:0] gray,
    output wire [WIDTH-1:0] bin
);
    genvar i;
    generate for (i = 0; i < WIDTH; i = i + 1) begin : g_bit
        assign bin[i] = ^(gray >> i);
    end endgenerate
endmodule


// Write pointer + full and almost-full flags (write domain)
module wptr_full #(
    parameter ADDR_WIDTH        = 4,
    parameter ALMOST_FULL_SPACE = 2
) (
    input  wire                  wclk,
    input  wire                  wrst_n,
    input  wire                  winc,
    input  wire [ADDR_WIDTH:0]   wq2_rptr,
    output reg                   wfull,
    output reg                   walmost_full,
    output wire [ADDR_WIDTH-1:0] waddr,
    output reg  [ADDR_WIDTH:0]   wptr
);
    reg  [ADDR_WIDTH:0] wbin;
    wire [ADDR_WIDTH:0] wbin_next  = wbin + (winc & ~wfull);
    wire [ADDR_WIDTH:0] wgray_next = (wbin_next >> 1) ^ wbin_next;

    // full: next gray write ptr equals synced read ptr with the top two bits inverted
    wire wfull_val = (wgray_next ==
                     {~wq2_rptr[ADDR_WIDTH:ADDR_WIDTH-1], wq2_rptr[ADDR_WIDTH-2:0]});

    // almost full: words in use after this cycle, as far as the write side knows. The synced read
    // pointer can only be old, so this never underestimates.
    wire [ADDR_WIDTH:0] wq2_rbin;
    gray2bin #(.WIDTH(ADDR_WIDTH+1)) u_g2b (.gray(wq2_rptr), .bin(wq2_rbin));
    wire [ADDR_WIDTH:0] wused_next = wbin_next - wq2_rbin;
    wire walmost_full_val = (wused_next >= (1 << ADDR_WIDTH) - ALMOST_FULL_SPACE);

    assign waddr = wbin[ADDR_WIDTH-1:0];

    always @(posedge wclk or negedge wrst_n)
        if (!wrst_n) {wbin, wptr} <= 0;
        else         {wbin, wptr} <= {wbin_next, wgray_next};

    always @(posedge wclk or negedge wrst_n)
        if (!wrst_n) {wfull, walmost_full} <= 2'b00;
        else         {wfull, walmost_full} <= {wfull_val, walmost_full_val};
endmodule


// Read pointer + empty and almost-empty flags (read domain)
module rptr_empty #(
    parameter ADDR_WIDTH         = 4,
    parameter ALMOST_EMPTY_WORDS = 2
) (
    input  wire                  rclk,
    input  wire                  rrst_n,
    input  wire                  rinc,
    input  wire [ADDR_WIDTH:0]   rq2_wptr,
    output reg                   rempty,
    output reg                   ralmost_empty,
    output wire [ADDR_WIDTH-1:0] raddr,
    output reg  [ADDR_WIDTH:0]   rptr
);
    reg  [ADDR_WIDTH:0] rbin;
    wire [ADDR_WIDTH:0] rbin_next  = rbin + (rinc & ~rempty);
    wire [ADDR_WIDTH:0] rgray_next = (rbin_next >> 1) ^ rbin_next;

    // empty: next gray read ptr equals synced write ptr
    wire rempty_val = (rgray_next == rq2_wptr);

    // almost empty: words left after this cycle, as far as the read side knows. The synced write
    // pointer can only be old, so this never overestimates.
    wire [ADDR_WIDTH:0] rq2_wbin;
    gray2bin #(.WIDTH(ADDR_WIDTH+1)) u_g2b (.gray(rq2_wptr), .bin(rq2_wbin));
    wire [ADDR_WIDTH:0] rleft_next = rq2_wbin - rbin_next;
    wire ralmost_empty_val = (rleft_next <= ALMOST_EMPTY_WORDS);

    assign raddr = rbin[ADDR_WIDTH-1:0];

    always @(posedge rclk or negedge rrst_n)
        if (!rrst_n) {rbin, rptr} <= 0;
        else         {rbin, rptr} <= {rbin_next, rgray_next};

    always @(posedge rclk or negedge rrst_n)
        if (!rrst_n) {rempty, ralmost_empty} <= 2'b11;
        else         {rempty, ralmost_empty} <= {rempty_val, ralmost_empty_val};
endmodule
