// =============================================================================
// Module      : debounce
// Description : Industrial-grade External Pin Debouncer & Edge Detector.
//               Includes 2-FF ASYNC_REG input synchronizer, configurable
//               debounce hold counter, and single-cycle rise/fall pulses.
// =============================================================================

`default_nettype none

module debounce #(
    parameter integer DEBOUNCE_CYCLES = 16, // Set e.g. 1_000_000 for 10ms @ 100MHz
    parameter         INIT_VAL        = 1'b0
) (
    input  wire clk,
    input  wire rst_n,
    input  wire din_async,

    output reg  dout,
    output reg  rise_pulse,
    output reg  fall_pulse
);

    localparam integer CNT_W = (DEBOUNCE_CYCLES > 1) ? $clog2(DEBOUNCE_CYCLES + 1) : 1;

    (* ASYNC_REG = "TRUE" *) reg s1;
    (* ASYNC_REG = "TRUE" *) reg s2;

    reg [CNT_W - 1:0] cnt;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s1         <= INIT_VAL;
            s2         <= INIT_VAL;
            dout       <= INIT_VAL;
            cnt        <= {CNT_W{1'b0}};
            rise_pulse <= 1'b0;
            fall_pulse <= 1'b0;
        end else begin
            s1         <= din_async;
            s2         <= s1;
            rise_pulse <= 1'b0;
            fall_pulse <= 1'b0;

            if (s2 == dout) begin
                cnt <= {CNT_W{1'b0}};
            end else if (cnt >= (DEBOUNCE_CYCLES - 1)) begin
                dout       <= s2;
                cnt        <= {CNT_W{1'b0}};
                rise_pulse <= (s2 == 1'b1);
                fall_pulse <= (s2 == 1'b0);
            end else begin
                cnt <= cnt + 1'b1;
            end
        end
    end

endmodule

`default_nettype wire
