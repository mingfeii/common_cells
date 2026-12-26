// =============================================================================
// Testbench   : tb_misc_io
// Description : Self-checking testbench for debounce, pwm_gen, and pulse_measure.
//               Connects pwm_gen directly into pulse_measure to verify exact
//               period & high-time duty measurement, plus tests glitch rejection
//               and clean edge detection in debounce.
// =============================================================================

`timescale 1ns/1ps
`default_nettype none

module tb_misc_io;

    reg clk   = 1'b0;
    reg rst_n = 1'b0;
    always #5 clk = ~clk;

    // 1. Debounce
    reg  din_async = 1'b0;
    wire deb_out, deb_rise, deb_fall;

    debounce #(.DEBOUNCE_CYCLES(8), .INIT_VAL(1'b0)) u_deb (
        .clk(clk), .rst_n(rst_n), .din_async(din_async),
        .dout(deb_out), .rise_pulse(deb_rise), .fall_pulse(deb_fall)
    );

    // 2. PWM -> Pulse Measure loopback
    reg         pwm_en     = 1'b0;
    reg  [15:0] pwm_period = 16'd40;
    reg  [15:0] pwm_duty   = 16'd15;
    wire        pwm_out, pwm_per_p;
    wire        meas_valid;
    wire [15:0] meas_high, meas_period;

    pwm_gen #(.WIDTH(16)) u_pwm (
        .clk(clk), .rst_n(rst_n), .enable(pwm_en),
        .cfg_period(pwm_period), .cfg_duty(pwm_duty),
        .pwm_out(pwm_out), .period_pulse(pwm_per_p)
    );

    pulse_measure #(.WIDTH(16)) u_meas (
        .clk(clk), .rst_n(rst_n), .sig_async(pwm_out),
        .meas_valid(meas_valid), .high_cycles(meas_high), .period_cycles(meas_period)
    );

    integer rise_cnt = 0, fall_cnt = 0;
    always @(posedge clk) begin
        if (rst_n) begin
            if (deb_rise) rise_cnt <= rise_cnt + 1;
            if (deb_fall) fall_cnt <= fall_cnt + 1;
        end
    end

    initial begin
        rst_n = 1'b0;
        repeat (5) @(negedge clk);
        rst_n = 1'b1;

        // CASE 1: Debounce rejects 4-cycle glitch, accepts 12-cycle press/release
        din_async = 1'b1; repeat (4) @(negedge clk);
        din_async = 1'b0; repeat (10) @(negedge clk);
        if (deb_out || (rise_cnt != 0)) $fatal(1, "Debounce failed to reject glitch");

        din_async = 1'b1; repeat (14) @(negedge clk);
        if (!deb_out || (rise_cnt != 1)) $fatal(1, "Debounce failed to assert on stable high");

        din_async = 1'b0; repeat (14) @(negedge clk);
        if (deb_out || (fall_cnt != 1)) $fatal(1, "Debounce failed to deassert on stable low");
        $display("CASE 1: debounce glitch rejection + edge pulses passed");

        // CASE 2: PWM (period=40, duty=15) -> Pulse Measure exact check
        pwm_en = 1'b1;
        @(posedge meas_valid);
        @(posedge clk);
        if ((meas_high !== 16'd15) || (meas_period !== 16'd40)) begin
            $fatal(1, "PWM/Measure #1 mismatch: high=%0d period=%0d", meas_high, meas_period);
        end

        // Dynamic duty update (shadow buffered -> takes effect cleanly on next period)
        pwm_period = 16'd50;
        pwm_duty   = 16'd22;
        @(posedge meas_valid);
        @(posedge meas_valid);
        @(posedge clk);
        if ((meas_high !== 16'd22) || (meas_period !== 16'd50)) begin
            $fatal(1, "PWM/Measure #2 mismatch: high=%0d period=%0d", meas_high, meas_period);
        end
        $display("CASE 2: shadow-buffered pwm_gen + pulse_measure exact check passed");
        $display("PASS tb_misc_io: ALL 2 TEST CASES PASSED");
        $finish;
    end

endmodule

`default_nettype wire
