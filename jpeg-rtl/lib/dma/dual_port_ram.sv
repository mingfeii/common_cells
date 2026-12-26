module dual_port_ram #(
  parameter  DATA_WIDTH        = 8,
  parameter  ADDR_WIDTH        = 5
  )(
  input                       clk_i,
  input                       rst_n_i,
  input [ADDR_WIDTH - 1 : 0]  wr_addr_i,
  input [DATA_WIDTH - 1 : 0]  wr_data_i,
  input                       wr_i,
  input  [ADDR_WIDTH - 1 : 0] rd_addr_i,
  output [DATA_WIDTH - 1 : 0] rd_data_o,
  input                       rd_i
);

reg [DATA_WIDTH - 1 : 0] ram_block [2 ** ADDR_WIDTH - 1 : 0];

reg [DATA_WIDTH - 1 : 0] rd_data;

always @( posedge clk_i )
  if( wr_i )
    ram_block[wr_addr_i] <= wr_data_i;
           
always @( posedge clk_i )
   if ( rd_i )
    rd_data <= ram_block[rd_addr_i];


assign rd_data_o = rd_data;

endmodule