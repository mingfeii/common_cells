// -----------------------------------------------------------------------------
// Module      : cdc_pulse_handshake
// Description : Closed-loop toggle handshake pulse synchronizer.
//               Generates one single-cycle dst_pulse per (src_valid && src_ready).
//               No destination backpressure; destination must accept all pulses.
//               Both local resets must derive from the same common async reset.
// -----------------------------------------------------------------------------
module cdc_pulse_handshake #(
  parameter int STAGES = 2
) (
  // Source clock domain
  input  logic src_clk,
  input  logic src_rst_n,
  input  logic src_valid,
  output logic src_ready,

  // Destination clock domain
  input  logic dst_clk,
  input  logic dst_rst_n,
  output logic dst_pulse
);

  logic req;
  logic ack;
  logic req_sync;
  logic ack_sync;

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
      req <= 1'b0;
    end else if (src_valid && src_ready) begin
      req <= ~req;
    end
  end

  // ---------------------------------------------------------------------------
  // Destination Domain Logic
  // ---------------------------------------------------------------------------
  always_ff @(posedge dst_clk or negedge dst_rst_n) begin
    if (!dst_rst_n) begin
      ack       <= 1'b0;
      dst_pulse <= 1'b0;
    end else begin
      dst_pulse <= (req_sync != ack);
      if (req_sync != ack) begin
        ack <= req_sync;
      end
    end
  end

endmodule : cdc_pulse_handshake
