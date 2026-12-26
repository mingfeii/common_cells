// -----------------------------------------------------------------------------
// Module      : reg_slice
// Description : Single-clock full-throughput valid/ready register slice
//               (2-entry skid buffer).
//               Breaks both forward (valid/data) and backward (ready)
//               combinational timing paths while sustaining 1 transfer/cycle
//               with zero bubbles.
//               Logical capacity is 2 words (main output register + skid
//               register). Active-low asynchronous reset clears both slots.
// -----------------------------------------------------------------------------
module reg_slice #(
  parameter WIDTH = 8
) (
  input  logic             clk,
  input  logic             rst_n,

  // Upstream (input) handshake interface
  input  logic [WIDTH-1:0] in_data,
  input  logic             in_valid,
  output logic             in_ready,

  // Downstream (output) handshake interface
  output logic [WIDTH-1:0] out_data,
  output logic             out_valid,
  input  logic             out_ready
);

  logic [WIDTH-1:0] skid_data;
  logic             skid_valid;

  logic             in_fire;
  logic             out_fire;

  // ---------------------------------------------------------------------------
  // Handshake Control (in_ready driven directly by FF, off reset combinational path)
  // ---------------------------------------------------------------------------
  assign in_ready = !skid_valid;
  assign in_fire  = in_valid && in_ready;
  assign out_fire = out_valid && out_ready;

  // ---------------------------------------------------------------------------
  // Main Output & Skid Buffer Registers
  // ---------------------------------------------------------------------------
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      out_data   <= '0;
      out_valid  <= 1'b0;
      skid_data  <= '0;
      skid_valid <= 1'b0;
    end else begin
      if (skid_valid) begin
        // Both slots occupied (in_ready == 0): wait for downstream to consume.
        if (out_fire) begin
          out_data   <= skid_data;
          out_valid  <= 1'b1;
          skid_valid <= 1'b0;
        end
      end else if (out_valid) begin
        // Main slot occupied, skid empty (in_ready == 1).
        if (in_fire && out_fire) begin
          out_data   <= in_data;
          out_valid  <= 1'b1;
        end else if (in_fire && !out_fire) begin
          skid_data  <= in_data;
          skid_valid <= 1'b1;
        end else if (!in_fire && out_fire) begin
          out_valid  <= 1'b0;
        end
      end else begin
        // Both slots empty (in_ready == 1).
        if (in_fire) begin
          out_data   <= in_data;
          out_valid  <= 1'b1;
        end
      end
    end
  end

  // synthesis translate_off
  initial begin
    if (WIDTH < 1) begin
      $fatal(1, "reg_slice: WIDTH (%0d) must be >= 1", WIDTH);
    end
  end
  // synthesis translate_on

endmodule
