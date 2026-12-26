module newton_clz #(
  parameter W = 30
)(
  input  [W-1:0]         data_i,
  output [$clog2(W)-1:0] clz_o
);

// Pad at the LSB side so every nonzero input retains its leading-zero count.
// The original all-zero result saturates at W-1, rather than returning W.
localparam TREE_W = W < 2 ? 2 : (1 << $clog2(W));
wire [$clog2(TREE_W)-1:0] tree_count;
wire [TREE_W-1:0] padded = {data_i, {(TREE_W-W){1'b0}}};
newton_clz_tree #(.W(TREE_W)) u_tree (
  .data_i(padded), .count_o(tree_count)
);
assign clz_o = (|data_i) ? tree_count : W-1;

endmodule

// W is a power of two, at least two. Each level selects one half of the word.
module newton_clz_tree #(
  parameter W = 32
)(
  input [W-1:0] data_i,
  output [$clog2(W)-1:0] count_o
);
generate
  if (W == 2) begin : g_leaf
    assign count_o = ~data_i[1];
  end else begin : g_branch
    wire [$clog2(W)-2:0] upper_count, lower_count;
    wire upper_nonzero = |data_i[W-1:W/2];
    newton_clz_tree #(.W(W/2)) u_upper (
      .data_i(data_i[W-1:W/2]), .count_o(upper_count)
    );
    newton_clz_tree #(.W(W/2)) u_lower (
      .data_i(data_i[W/2-1:0]), .count_o(lower_count)
    );
    assign count_o = upper_nonzero ? {1'b0, upper_count} :
                                     {1'b1, lower_count};
  end
endgenerate
endmodule

// Normalize and count in the same conditional-shift network. A separate CLZ
// followed by a barrel shifter serializes two selection networks. Padding at
// the LSB preserves both the unsigned normalized value and the zero convention.
module newton_normalize #(
  parameter W = 18
)(
  input [W-1:0] data_i,
  output [W-1:0] normalized_o,
  output [$clog2(W)-1:0] clz_o
);
localparam TREE_W = W < 2 ? 2 : (1 << $clog2(W));
localparam STAGES = $clog2(TREE_W);
wire [TREE_W-1:0] stage_word [0:STAGES];
wire [STAGES-1:0] shift_count;
assign stage_word[0] = {data_i, {(TREE_W-W){1'b0}}};
for (genvar level=0; level<STAGES; level=level+1) begin : g_shift
  localparam SHIFT = TREE_W >> (level+1);
  wire shift_needed = ~(|stage_word[level][TREE_W-1:TREE_W-SHIFT]);
  assign stage_word[level+1] = shift_needed ?
      (stage_word[level] << SHIFT) : stage_word[level];
  assign shift_count[STAGES-1-level] = shift_needed;
end
assign normalized_o = stage_word[STAGES][TREE_W-1 -: W];
assign clz_o = (|data_i) ? shift_count : W-1;
endmodule
