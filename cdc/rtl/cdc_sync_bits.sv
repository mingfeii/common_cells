// -----------------------------------------------------------------------------
// Module      : cdc_sync_bits
// Description : Multi-stage flip-flop synchronizer for single-bit level
//               signals, independent status bits, or registered Gray code.
//               NOT a coherent arbitrary multi-bit bus synchronizer.
//               Source domain must register async_i to eliminate glitches.
// -----------------------------------------------------------------------------
module cdc_sync_bits #(
  parameter int WIDTH  = 1,
  parameter int STAGES = 2
) (
  input  logic             dst_clk,
  input  logic             dst_rst_n,
  input  logic [WIDTH-1:0] async_i,
  output logic [WIDTH-1:0] sync_o
);

  (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *)
  logic [WIDTH-1:0] pipe [0:STAGES-1];

  always_ff @(posedge dst_clk or negedge dst_rst_n) begin
    if (!dst_rst_n) begin
      for (int i = 0; i < STAGES; i++) begin
        pipe[i] <= '0;
      end
    end else begin
      pipe[0] <= async_i;
      for (int i = 1; i < STAGES; i++) begin
        pipe[i] <= pipe[i-1];
      end
    end
  end

  assign sync_o = pipe[STAGES-1];

  // synthesis translate_off
  initial begin
    if (WIDTH < 1 || STAGES < 2) begin
      $fatal(
        1,
        "cdc_sync_bits: invalid parameters (WIDTH=%0d, STAGES=%0d); require WIDTH >= 1, STAGES >= 2",
        WIDTH,
        STAGES
      );
    end
  end
  // synthesis translate_on

endmodule : cdc_sync_bits
