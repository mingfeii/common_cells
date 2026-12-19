// -----------------------------------------------------------------------------
// Module      : cdc_gray_counter
// Description : Binary-to-Gray counter with CDC synchronization and
//               combinational Gray-to-binary decoding in the destination domain.
//               Each source clock edge advances by 0 or 1 (including wrap).
//               Only the registered src_gray bus crosses the clock boundary.
// -----------------------------------------------------------------------------
module cdc_gray_counter #(
  parameter int WIDTH  = 8,
  parameter int STAGES = 2
) (
  // Source clock domain
  input  logic             src_clk,
  input  logic             src_rst_n,
  input  logic             src_inc,
  output logic [WIDTH-1:0] src_bin,
  output logic [WIDTH-1:0] src_gray,

  // Destination clock domain
  input  logic             dst_clk,
  input  logic             dst_rst_n,
  output logic [WIDTH-1:0] dst_gray,
  output logic [WIDTH-1:0] dst_bin
);

  logic [WIDTH-1:0] next_bin;

  // ---------------------------------------------------------------------------
  // Source Domain Counter & Gray Encoder
  // ---------------------------------------------------------------------------
  assign next_bin = src_bin + WIDTH'(src_inc);

  always_ff @(posedge src_clk or negedge src_rst_n) begin
    if (!src_rst_n) begin
      src_bin  <= '0;
      src_gray <= '0;
    end else begin
      src_bin  <= next_bin;
      src_gray <= next_bin ^ (next_bin >> 1);
    end
  end

  // ---------------------------------------------------------------------------
  // Gray Bus Synchronizer
  // ---------------------------------------------------------------------------
  cdc_sync_bits #(
    .WIDTH  (WIDTH),
    .STAGES (STAGES)
  ) u_gray (
    .dst_clk   (dst_clk),
    .dst_rst_n (dst_rst_n),
    .async_i   (src_gray),
    .sync_o    (dst_gray)
  );

  // ---------------------------------------------------------------------------
  // Destination Domain Gray-to-Binary Decoder
  // ---------------------------------------------------------------------------
  for (genvar b = 0; b < WIDTH; b++) begin : g_decode
    assign dst_bin[b] = ^(dst_gray >> b);
  end

  // synthesis translate_off
  initial begin
    if (WIDTH < 1) begin
      $fatal(1, "cdc_gray_counter: WIDTH (%0d) must be >= 1", WIDTH);
    end
  end
  // synthesis translate_on

endmodule : cdc_gray_counter
