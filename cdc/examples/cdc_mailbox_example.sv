// -----------------------------------------------------------------------------
// Module      : cdc_mailbox_example
// Description : Complete synthesizable CDC integration example combining a
//               common asynchronous reset, two local reset synchronizers, and
//               a bundled-data MCP mailbox (cdc_mcp_handshake).
// -----------------------------------------------------------------------------
module cdc_mailbox_example #(
  parameter int WIDTH  = 32,
  parameter int STAGES = 2
) (
  // Common asynchronous reset
  input  logic             arst_n,

  // Source clock domain
  input  logic             src_clk,
  input  logic [WIDTH-1:0] src_data,
  input  logic             src_valid,
  output logic             src_ready,

  // Destination clock domain
  input  logic             dst_clk,
  output logic [WIDTH-1:0] dst_data,
  output logic             dst_valid,
  input  logic             dst_ready
);

  logic src_rst_n;
  logic dst_rst_n;

  cdc_reset_sync #(
    .STAGES (STAGES)
  ) u_src_reset (
    .clk    (src_clk),
    .arst_n (arst_n),
    .rst_n  (src_rst_n)
  );

  cdc_reset_sync #(
    .STAGES (STAGES)
  ) u_dst_reset (
    .clk    (dst_clk),
    .arst_n (arst_n),
    .rst_n  (dst_rst_n)
  );

  cdc_mcp_handshake #(
    .WIDTH  (WIDTH),
    .STAGES (STAGES)
  ) u_mailbox (
    .src_clk   (src_clk),
    .src_rst_n (src_rst_n),
    .src_data  (src_data),
    .src_valid (src_valid),
    .src_ready (src_ready),
    .dst_clk   (dst_clk),
    .dst_rst_n (dst_rst_n),
    .dst_data  (dst_data),
    .dst_valid (dst_valid),
    .dst_ready (dst_ready)
  );

endmodule : cdc_mailbox_example
