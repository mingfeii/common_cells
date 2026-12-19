// -----------------------------------------------------------------------------
// Module      : cdc_fifo_1deep
// Description : Single-word logical-capacity asynchronous FIFO using two
//               physical storage registers and 1-bit toggle pointers
//               (Cummings SNUG 2008, Sections 5.8.2 / 12.3).
//               FWFT interface: rdata is valid only when rvalid == 1; consume
//               at (rvalid && rready). Storage array intentionally has no reset.
//               NOTE: This is NOT a two-word-capacity FIFO.
// -----------------------------------------------------------------------------
module cdc_fifo_1deep #(
  parameter int WIDTH  = 8,
  parameter int STAGES = 2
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

  logic [WIDTH-1:0] mem [0:1];
  logic             wptr;
  logic             rptr;
  logic             wptr_sync;
  logic             rptr_sync;

  // ---------------------------------------------------------------------------
  // Pointer Synchronizers
  // ---------------------------------------------------------------------------
  cdc_sync_bits #(
    .WIDTH  (1),
    .STAGES (STAGES)
  ) u_wptr (
    .dst_clk   (rclk),
    .dst_rst_n (rrst_n),
    .async_i   (wptr),
    .sync_o    (wptr_sync)
  );

  cdc_sync_bits #(
    .WIDTH  (1),
    .STAGES (STAGES)
  ) u_rptr (
    .dst_clk   (wclk),
    .dst_rst_n (wrst_n),
    .async_i   (rptr),
    .sync_o    (rptr_sync)
  );

  // ---------------------------------------------------------------------------
  // Status & Data Path
  // ---------------------------------------------------------------------------
  assign wready = wrst_n && (wptr == rptr_sync);
  assign rvalid = rrst_n && (rptr != wptr_sync);
  assign rdata  = mem[rptr];

  // ---------------------------------------------------------------------------
  // Write Domain Logic
  // ---------------------------------------------------------------------------
  always_ff @(posedge wclk) begin
    if (wvalid && wready) begin
      mem[wptr] <= wdata;
    end
  end

  always_ff @(posedge wclk or negedge wrst_n) begin
    if (!wrst_n) begin
      wptr <= 1'b0;
    end else if (wvalid && wready) begin
      wptr <= ~wptr;
    end
  end

  // ---------------------------------------------------------------------------
  // Read Domain Logic
  // ---------------------------------------------------------------------------
  always_ff @(posedge rclk or negedge rrst_n) begin
    if (!rrst_n) begin
      rptr <= 1'b0;
    end else if (rvalid && rready) begin
      rptr <= ~rptr;
    end
  end

  // synthesis translate_off
  initial begin
    if (WIDTH < 1) begin
      $fatal(1, "cdc_fifo_1deep: WIDTH (%0d) must be >= 1", WIDTH);
    end
  end
  // synthesis translate_on

endmodule : cdc_fifo_1deep
