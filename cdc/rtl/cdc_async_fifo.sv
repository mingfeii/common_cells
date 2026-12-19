// -----------------------------------------------------------------------------
// Module      : cdc_async_fifo
// Description : Gray-pointer asynchronous FIFO with DEPTH = 2**ADDR_WIDTH
//               (ADDR_WIDTH >= 1, WIDTH >= 1).
//               Implemented with registers/distributed RAM and asynchronous
//               read (FWFT). Do NOT substitute a synchronous-read block RAM
//               without adapting the read interface.
// -----------------------------------------------------------------------------
module cdc_async_fifo #(
  parameter int WIDTH      = 8,
  parameter int ADDR_WIDTH = 3,
  parameter int STAGES     = 2
) (
  // Write clock domain
  input  logic             wclk,
  input  logic             wrst_n,
  input  logic [WIDTH-1:0] wdata,
  input  logic             wvalid,
  output logic             wready,

  // Read clock domain
  input  logic             rclk,
  input  logic             rrst_n,
  output logic [WIDTH-1:0] rdata,
  output logic             rvalid,
  input  logic             rready
);

  localparam int                   DEPTH     = 1 << ADDR_WIDTH;
  localparam int                   PTR_WIDTH = ADDR_WIDTH + 1;
  localparam logic [PTR_WIDTH-1:0] FULL_MASK = PTR_WIDTH'(2'b11) << (ADDR_WIDTH - 1);

  logic [WIDTH-1:0]     mem [0:DEPTH-1];

  logic [PTR_WIDTH-1:0] wbin;
  logic [PTR_WIDTH-1:0] rbin;
  logic [PTR_WIDTH-1:0] wgray;
  logic [PTR_WIDTH-1:0] rgray;
  logic [PTR_WIDTH-1:0] wgray_sync;
  logic [PTR_WIDTH-1:0] rgray_sync;

  logic                 w_en;
  logic                 r_en;
  logic [PTR_WIDTH-1:0] wbin_next;
  logic [PTR_WIDTH-1:0] rbin_next;
  logic [PTR_WIDTH-1:0] wgray_next;
  logic [PTR_WIDTH-1:0] rgray_next;

  // ---------------------------------------------------------------------------
  // Gray Pointer Synchronizers
  // ---------------------------------------------------------------------------
  cdc_sync_bits #(
    .WIDTH  (PTR_WIDTH),
    .STAGES (STAGES)
  ) u_wptr (
    .dst_clk   (rclk),
    .dst_rst_n (rrst_n),
    .async_i   (wgray),
    .sync_o    (wgray_sync)
  );

  cdc_sync_bits #(
    .WIDTH  (PTR_WIDTH),
    .STAGES (STAGES)
  ) u_rptr (
    .dst_clk   (wclk),
    .dst_rst_n (wrst_n),
    .async_i   (rgray),
    .sync_o    (rgray_sync)
  );

  // ---------------------------------------------------------------------------
  // Status, Next-Pointer & Data Path
  // ---------------------------------------------------------------------------
  assign wready     = wrst_n && (wgray != (rgray_sync ^ FULL_MASK));
  assign rvalid     = rrst_n && (rgray != wgray_sync);
  assign rdata      = mem[rbin[ADDR_WIDTH-1:0]];

  assign w_en       = wvalid && wready;
  assign r_en       = rvalid && rready;
  assign wbin_next  = wbin + PTR_WIDTH'(w_en);
  assign rbin_next  = rbin + PTR_WIDTH'(r_en);
  assign wgray_next = wbin_next ^ (wbin_next >> 1);
  assign rgray_next = rbin_next ^ (rbin_next >> 1);

  // ---------------------------------------------------------------------------
  // Write Domain Logic
  // ---------------------------------------------------------------------------
  always_ff @(posedge wclk) begin
    if (w_en) begin
      mem[wbin[ADDR_WIDTH-1:0]] <= wdata;
    end
  end

  always_ff @(posedge wclk or negedge wrst_n) begin
    if (!wrst_n) begin
      wbin  <= '0;
      wgray <= '0;
    end else begin
      wbin  <= wbin_next;
      wgray <= wgray_next;
    end
  end

  // ---------------------------------------------------------------------------
  // Read Domain Logic
  // ---------------------------------------------------------------------------
  always_ff @(posedge rclk or negedge rrst_n) begin
    if (!rrst_n) begin
      rbin  <= '0;
      rgray <= '0;
    end else begin
      rbin  <= rbin_next;
      rgray <= rgray_next;
    end
  end

  // synthesis translate_off
  initial begin
    if (WIDTH < 1 || ADDR_WIDTH < 1) begin
      $fatal(
        1,
        "cdc_async_fifo: invalid parameters (WIDTH=%0d, ADDR_WIDTH=%0d); require >= 1",
        WIDTH,
        ADDR_WIDTH
      );
    end
  end
  // synthesis translate_on

endmodule : cdc_async_fifo
