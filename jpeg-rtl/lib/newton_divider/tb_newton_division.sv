`timescale 1ns/1ps

module tb_newton_division;

localparam N = 46;
localparam M = 30;
localparam LATENCY = 6;
localparam TEST_COUNT = 512;

reg clk, rst_n;
reg signed [N-1:0] dividend;
reg signed [M-1:0] divisor;
reg valid_in;
wire signed [N-1:0] quotient;
wire valid_out;
wire div_by_zero;

newton_division #(.N(N), .M(M)) u_dut (
  .clk_i(clk),
  .rst_n_i(rst_n),
  .dividend_i(dividend),
  .divisor_i(divisor),
  .valid_i(valid_in),
  .quotient_o(quotient),
  .valid_o(valid_out),
  .div_by_zero_o(div_by_zero)
);

always #5 clk = ~clk;

reg signed [N-1:0] expected_q [0:TEST_COUNT-1];
reg expected_zero [0:TEST_COUNT-1];
integer write_count, read_count, pass_count, fail_count;
integer i;
reg signed [N:0] quotient_error;
reg [N:0] max_abs_error;
reg signed [N-1:0] next_dividend;
reg signed [M-1:0] next_divisor;
reg signed [N-1:0] expected_value;

always @(posedge clk) begin
  if (valid_out) begin
    if (read_count >= write_count) begin
      fail_count = fail_count + 1;
      $display("[FAIL] unexpected valid_o");
    end else if (div_by_zero !== expected_zero[read_count]) begin
      fail_count = fail_count + 1;
      $display("[FAIL] index=%0d expected zero=%0d, got zero=%0d",
               read_count, expected_zero[read_count], div_by_zero);
    end else begin
      quotient_error = $signed(quotient) - $signed(expected_q[read_count]);
      if (quotient_error < 0)
        quotient_error = -quotient_error;
      if (quotient_error > max_abs_error)
        max_abs_error = quotient_error;
      pass_count = pass_count + 1;
    end
    read_count = read_count + 1;
  end
end

task automatic drive_case;
  input signed [N-1:0] dend;
  input signed [M-1:0] dsor;
  begin
    @(negedge clk);
    dividend = dend;
    divisor = dsor;
    valid_in = 1'b1;
    if (dsor == 0) begin
      expected_q[write_count] = '0;
      expected_zero[write_count] = 1'b1;
    end else begin
      expected_q[write_count] = dend / dsor;
      expected_zero[write_count] = 1'b0;
    end
    write_count = write_count + 1;
  end
endtask

initial begin
  clk = 0;
  rst_n = 0;
  valid_in = 0;
  dividend = 0;
  divisor = 0;
  write_count = 0;
  read_count = 0;
  pass_count = 0;
  fail_count = 0;
  max_abs_error = 0;

  repeat (4) @(posedge clk);
  rst_n = 1;

  // Directed arithmetic, signs, minimum normal divisor, and divide-by-zero.
  drive_case(46'sd100000, 30'sd10);
  drive_case(-46'sd100000, 30'sd10);
  drive_case(46'sd100000, -30'sd10);
  drive_case(-46'sd100000, -30'sd10);
  drive_case(46'sd4096000, 30'sd1000);
  drive_case(-46'sd4096000, 30'sd1000);
  drive_case(46'sd1, 30'sd1);
  drive_case(-46'sd1, 30'sd1);
  drive_case(46'sd1, 30'sd0);
  drive_case(-46'sd1, 30'sd0);

  // Continuous full-throughput random traffic. Avoid quotients outside signed N-bit range.
  for (i = 0; i < 500; i = i + 1) begin
    next_dividend = $signed({$random, $random}) >>> 18;
    next_divisor = $signed($random);
    if (next_divisor == 0)
      next_divisor = 1;
    if (next_divisor == -(30'sd1 <<< (M-1)))
      next_divisor = 1;
    drive_case(next_dividend, next_divisor);
  end

  @(negedge clk);
  valid_in = 1'b0;
  dividend = '0;
  divisor = '0;

  wait (read_count == write_count);
  repeat (2) @(posedge clk);

  $display("========================================");
  $display("PASS=%0d FAIL=%0d TOTAL=%0d MAX_ABS_QUOTIENT_ERROR=%0d",
           pass_count, fail_count, write_count, max_abs_error);
  $display("========================================");
  if (fail_count != 0)
    $fatal(1, "newton_division verification failed");
  $finish;
end

initial begin
  $dumpfile("tb_newton_division.vcd");
  $dumpvars(0, tb_newton_division);
end

endmodule
