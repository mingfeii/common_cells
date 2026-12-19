// -----------------------------------------------------------------------------
// Module      : cdc_reset_sync
// Description : Reset synchronizer with asynchronous assertion and synchronous
//               de-assertion to the local clock domain.
//               Requires STAGES >= 2.
// -----------------------------------------------------------------------------
module cdc_reset_sync #(
  parameter int STAGES = 2
) (
  input  logic clk,
  input  logic arst_n,
  output logic rst_n
);

  (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *)
  logic [STAGES-1:0] pipe;

  always_ff @(posedge clk or negedge arst_n) begin
    if (!arst_n) begin
      pipe <= '0;
    end else begin
      pipe <= {pipe[STAGES-2:0], 1'b1};
    end
  end

  assign rst_n = pipe[STAGES-1];

  // synthesis translate_off
  initial begin
    if (STAGES < 2) begin
      $fatal(1, "cdc_reset_sync: STAGES (%0d) must be >= 2", STAGES);
    end
  end
  // synthesis translate_on

endmodule : cdc_reset_sync
