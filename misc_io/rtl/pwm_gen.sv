// =============================================================================
// Module      : pwm_gen
// Description : Glitch-Free Shadow-Buffered PWM Generator.
//               Period and duty updates are latched cleanly at period boundary
//               (cnt == 0), preventing mid-cycle runt pulses on laser/motor
//               control outputs.
// =============================================================================

`default_nettype none

module pwm_gen #(
    parameter integer WIDTH = 16
) (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               enable,

    // Period = cfg_period cycles (must be >= 1); high time = cfg_duty cycles
    input  wire [WIDTH - 1:0] cfg_period,
    input  wire [WIDTH - 1:0] cfg_duty,

    output reg                pwm_out,
    output reg                period_pulse
);

    reg [WIDTH - 1:0] cnt;
    reg [WIDTH - 1:0] period_shadow;
    reg [WIDTH - 1:0] duty_shadow;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt           <= {WIDTH{1'b0}};
            period_shadow <= {{(WIDTH - 1){1'b0}}, 1'b1};
            duty_shadow   <= {WIDTH{1'b0}};
            pwm_out       <= 1'b0;
            period_pulse  <= 1'b0;
        end else if (!enable) begin
            cnt           <= {WIDTH{1'b0}};
            period_shadow <= (cfg_period == {WIDTH{1'b0}}) ? {{(WIDTH - 1){1'b0}}, 1'b1} : cfg_period;
            duty_shadow   <= cfg_duty;
            pwm_out       <= 1'b0;
            period_pulse  <= 1'b0;
        end else begin
            period_pulse <= 1'b0;
            pwm_out      <= (cnt < duty_shadow);

            if (cnt >= (period_shadow - 1'b1)) begin
                cnt           <= {WIDTH{1'b0}};
                period_shadow <= (cfg_period == {WIDTH{1'b0}}) ? {{(WIDTH - 1){1'b0}}, 1'b1} : cfg_period;
                duty_shadow   <= cfg_duty;
                period_pulse  <= 1'b1;
            end else begin
                cnt <= cnt + 1'b1;
            end
        end
    end

endmodule

`default_nettype wire
