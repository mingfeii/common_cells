// =============================================================================
// Module      : pulse_measure
// Description : External Signal High-Width & Period Measurement Engine.
//               Includes 2-FF ASYNC_REG input synchronizer; emits a 1-cycle
//               meas_valid pulse on every rising edge with exact high_cycles
//               and period_cycles of the completed cycle.
// =============================================================================

`default_nettype none

module pulse_measure #(
    parameter integer WIDTH = 32
) (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               sig_async,

    output reg                meas_valid,
    output reg  [WIDTH - 1:0] high_cycles,
    output reg  [WIDTH - 1:0] period_cycles
);

    (* ASYNC_REG = "TRUE" *) reg s1;
    (* ASYNC_REG = "TRUE" *) reg s2;
    reg                          s2_prev;

    reg               armed;
    reg [WIDTH - 1:0] cur_high;
    reg [WIDTH - 1:0] cur_period;

    wire sig_rise = !s2_prev && s2;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s1            <= 1'b0;
            s2            <= 1'b0;
            s2_prev       <= 1'b0;
            armed         <= 1'b0;
            cur_high      <= {WIDTH{1'b0}};
            cur_period    <= {WIDTH{1'b0}};
            meas_valid    <= 1'b0;
            high_cycles   <= {WIDTH{1'b0}};
            period_cycles <= {WIDTH{1'b0}};
        end else begin
            s1         <= sig_async;
            s2         <= s1;
            s2_prev    <= s2;
            meas_valid <= 1'b0;

            if (sig_rise) begin
                if (armed) begin
                    meas_valid    <= 1'b1;
                    high_cycles   <= cur_high;
                    period_cycles <= cur_period;
                end
                armed      <= 1'b1;
                cur_high   <= {{(WIDTH - 1){1'b0}}, 1'b1};
                cur_period <= {{(WIDTH - 1){1'b0}}, 1'b1};
            end else if (armed) begin
                cur_period <= cur_period + 1'b1;
                if (s2) begin
                    cur_high <= cur_high + 1'b1;
                end
            end
        end
    end

endmodule

`default_nettype wire
