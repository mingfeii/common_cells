// -----------------------------------------------------------------------------
// Module      : cdc_mcp_handshake
// Description : Bundled-data multi-cycle path (MCP) mailbox with one
//               outstanding word (WIDTH >= 1).
//               ACK toggles only after the destination consumes the word
//               (dst_valid && dst_ready), ensuring hold_data remains stable
//               until safely captured and retired.
//               NOTE: Constrain the hold_data -> dst_data path per
//                     constraints/README.md.
// -----------------------------------------------------------------------------
module cdc_mcp_handshake #(
  parameter int WIDTH  = 8,
  parameter int STAGES = 2
) (
  // Source clock domain
  input  logic             src_clk,
  input  logic             src_rst_n,
  input  logic [WIDTH-1:0] src_data,
  input  logic             src_valid,
  output logic             src_ready,

  // Destination clock domain
  input  logic             dst_clk,
  input  logic             dst_rst_n,
  output logic [WIDTH-1:0] dst_data,
  output logic             dst_valid,
  input  logic             dst_ready
);

  logic [WIDTH-1:0] hold_data;
  logic             req;
  logic             ack;
  logic             req_sync;
  logic             ack_sync;

  // ---------------------------------------------------------------------------
  // Request / Acknowledge Synchronizers
  // ---------------------------------------------------------------------------
  cdc_sync_bits #(
    .WIDTH  (1),
    .STAGES (STAGES)
  ) u_req (
    .dst_clk   (dst_clk),
    .dst_rst_n (dst_rst_n),
    .async_i   (req),
    .sync_o    (req_sync)
  );

  cdc_sync_bits #(
    .WIDTH  (1),
    .STAGES (STAGES)
  ) u_ack (
    .dst_clk   (src_clk),
    .dst_rst_n (src_rst_n),
    .async_i   (ack),
    .sync_o    (ack_sync)
  );

  // ---------------------------------------------------------------------------
  // Source Domain Logic
  // ---------------------------------------------------------------------------
  assign src_ready = src_rst_n && (req == ack_sync);

  always_ff @(posedge src_clk or negedge src_rst_n) begin
    if (!src_rst_n) begin
      hold_data <= '0;
      req       <= 1'b0;
    end else if (src_valid && src_ready) begin
      hold_data <= src_data;
      req       <= ~req;
    end
  end

  // ---------------------------------------------------------------------------
  // Destination Domain Logic
  // ---------------------------------------------------------------------------
  always_ff @(posedge dst_clk or negedge dst_rst_n) begin
    if (!dst_rst_n) begin
      dst_data  <= '0;
      dst_valid <= 1'b0;
      ack       <= 1'b0;
    end else if (dst_valid) begin
      if (dst_ready) begin
        dst_valid <= 1'b0;
        ack       <= req_sync;
      end
    end else if (req_sync != ack) begin
      dst_data  <= hold_data;
      dst_valid <= 1'b1;
    end
  end

  // synthesis translate_off
  initial begin
    if (WIDTH < 1) begin
      $fatal(1, "cdc_mcp_handshake: WIDTH (%0d) must be >= 1", WIDTH);
    end
  end
  // synthesis translate_on

endmodule : cdc_mcp_handshake
