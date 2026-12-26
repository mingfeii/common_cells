module str_w2p #(
    parameter int PW  = 24,
    parameter int BPP = PW / 8,
    parameter int BIG_ENDIAN = 1
)(
    input  logic           clk,
    input  logic           rst_n,

    input  logic           i_valid,
    output logic           i_ready,
    input  logic           i_eof,
    input  logic [PW-1:0]  i_data,
    input  logic [BPP-1:0] i_byte_strobe,

    output logic           o_valid,
    output logic [7:0]     o_data,
    input  logic           o_ready,
    output logic           o_eof
);


    logic [PW-1:0] data_buf;
    logic           eof_buf;

    logic [$clog2(BPP+1)-1:0] byte_left;
    logic [$clog2(BPP)-1:0]   byte_idx;
    logic                     busy;


    function automatic logic [$clog2(BPP+1)-1:0] count_valid_bytes(
        input logic [BPP-1:0] strb
    );
        int i;
        begin
            count_valid_bytes = 0;
            for(i = 0; i < BPP; i++) begin
                if(strb[i]) count_valid_bytes++;
            end
        end
    endfunction


    logic in_fire;
    logic out_fire;
    logic last_byte_fire;

    assign o_valid = busy;
    assign out_fire = o_valid && o_ready;
    
    // 只有当下游真正握手了最后一字节，才叫 last_byte_fire
    assign last_byte_fire = out_fire && (byte_left == 1);

    // 允许在最后一字节握手的同周期载入新数据
    assign i_ready = !busy || last_byte_fire;
    assign in_fire = i_valid && i_ready;


    assign o_data = data_buf[byte_idx*8 +: 8];
    assign o_eof  = busy && (byte_left == 1) && eof_buf;

    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            busy      <= 1'b0;
            data_buf  <= '0;
            eof_buf   <= 1'b0;
            byte_left <= '0;
            byte_idx  <= '0;
        end
        else begin
            if(in_fire) begin
                data_buf  <= i_data;
                eof_buf   <= i_eof;
                byte_left <= count_valid_bytes(i_byte_strobe);
                byte_idx  <= BIG_ENDIAN ? count_valid_bytes(i_byte_strobe) - 1 : '0;
                busy      <= 1'b1; 
            end
            else if(out_fire) begin
                if(byte_left == 1) begin
                    busy      <= 1'b0;
                    byte_left <= '0;
                    byte_idx  <= '0;
                end
                else begin
                    byte_left <= byte_left - 1'b1;
                    byte_idx  <= BIG_ENDIAN ? byte_idx - 1'b1 : byte_idx + 1'b1;
                end
            end
        end
    end

endmodule