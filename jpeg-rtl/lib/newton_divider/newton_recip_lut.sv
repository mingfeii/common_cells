module newton_recip_lut (
  input  [5:0]  addr_i,
  output [17:0] data_o
);

// Q0.18 midpoint estimates of 1/(1 + addr_i / 64).
// Values are constants so this module is portable synthesizable RTL.
reg [17:0] reciprocal_lut;
always_comb begin
  case (addr_i)
      6'd0: reciprocal_lut = 18'h3f810;
      6'd1: reciprocal_lut = 18'h3e88d;
      6'd2: reciprocal_lut = 18'h3d981;
      6'd3: reciprocal_lut = 18'h3cae7;
      6'd4: reciprocal_lut = 18'h3bcbb;
      6'd5: reciprocal_lut = 18'h3aef7;
      6'd6: reciprocal_lut = 18'h3a197;
      6'd7: reciprocal_lut = 18'h39496;
      6'd8: reciprocal_lut = 18'h387f2;
      6'd9: reciprocal_lut = 18'h37ba5;
      6'd10: reciprocal_lut = 18'h36fae;
      6'd11: reciprocal_lut = 18'h36407;
      6'd12: reciprocal_lut = 18'h358ae;
      6'd13: reciprocal_lut = 18'h34da0;
      6'd14: reciprocal_lut = 18'h342da;
      6'd15: reciprocal_lut = 18'h3385a;
      6'd16: reciprocal_lut = 18'h32e1d;
      6'd17: reciprocal_lut = 18'h3241f;
      6'd18: reciprocal_lut = 18'h31a60;
      6'd19: reciprocal_lut = 18'h310dd;
      6'd20: reciprocal_lut = 18'h30793;
      6'd21: reciprocal_lut = 18'h2fe81;
      6'd22: reciprocal_lut = 18'h2f5a4;
      6'd23: reciprocal_lut = 18'h2ecfc;
      6'd24: reciprocal_lut = 18'h2e485;
      6'd25: reciprocal_lut = 18'h2dc3f;
      6'd26: reciprocal_lut = 18'h2d428;
      6'd27: reciprocal_lut = 18'h2cc3e;
      6'd28: reciprocal_lut = 18'h2c47f;
      6'd29: reciprocal_lut = 18'h2bceb;
      6'd30: reciprocal_lut = 18'h2b581;
      6'd31: reciprocal_lut = 18'h2ae3e;
      6'd32: reciprocal_lut = 18'h2a721;
      6'd33: reciprocal_lut = 18'h2a02a;
      6'd34: reciprocal_lut = 18'h29957;
      6'd35: reciprocal_lut = 18'h292a7;
      6'd36: reciprocal_lut = 18'h28c19;
      6'd37: reciprocal_lut = 18'h285ad;
      6'd38: reciprocal_lut = 18'h27f60;
      6'd39: reciprocal_lut = 18'h27933;
      6'd40: reciprocal_lut = 18'h27324;
      6'd41: reciprocal_lut = 18'h26d32;
      6'd42: reciprocal_lut = 18'h2675d;
      6'd43: reciprocal_lut = 18'h261a3;
      6'd44: reciprocal_lut = 18'h25c05;
      6'd45: reciprocal_lut = 18'h25681;
      6'd46: reciprocal_lut = 18'h25116;
      6'd47: reciprocal_lut = 18'h24bc4;
      6'd48: reciprocal_lut = 18'h2468b;
      6'd49: reciprocal_lut = 18'h24169;
      6'd50: reciprocal_lut = 18'h23c5e;
      6'd51: reciprocal_lut = 18'h23769;
      6'd52: reciprocal_lut = 18'h2328a;
      6'd53: reciprocal_lut = 18'h22dc1;
      6'd54: reciprocal_lut = 18'h2290c;
      6'd55: reciprocal_lut = 18'h2246b;
      6'd56: reciprocal_lut = 18'h21fde;
      6'd57: reciprocal_lut = 18'h21b64;
      6'd58: reciprocal_lut = 18'h216fd;
      6'd59: reciprocal_lut = 18'h212a8;
      6'd60: reciprocal_lut = 18'h20e65;
      6'd61: reciprocal_lut = 18'h20a33;
      6'd62: reciprocal_lut = 18'h20612;
      default: reciprocal_lut = 18'h20202;
  endcase
end

assign data_o = reciprocal_lut;

endmodule
