// =============================================================================
// Module      : avalon_mm_ddr_sim
// Description : Simulation-only Dual-Port Avalon-MM Burst Slave DDR Model.
//               Provides independent Burst Read Slave and Burst Write Slave
//               ports backed by a shared 32-bit word memory array, with
//               optional random waitrequest backpressure to stress-test DMAs.
// =============================================================================

module avalon_mm_ddr_sim #(
    parameter AW        = 32,
    parameter BL        = 3,
    parameter MEM_WORDS = 65536   // 256 KB simulated DDR space
) (
    input  logic              clk_i,
    input  logic              rst_n_i,
    input  logic              rand_stall_en_i,

    // Avalon-MM Burst Read Slave Port (connect to dma_r)
    input  logic [AW - 1 : 0] avs_rd_address_i,
    input  logic              avs_rd_read_i,
    input  logic [BL : 0]     avs_rd_burstcount_i,
    output logic [31 : 0]     avs_rd_readdata_o,
    output logic              avs_rd_readdatavalid_o,
    output logic              avs_rd_waitrequest_o,

    // Avalon-MM Burst Write Slave Port (connect to dma_w)
    input  logic [AW - 1 : 0] avs_wr_address_i,
    input  logic              avs_wr_write_i,
    input  logic [BL : 0]     avs_wr_burstcount_i,
    input  logic [31 : 0]     avs_wr_writedata_i,
    input  logic [3 : 0]      avs_wr_byteenable_i,
    output logic              avs_wr_waitrequest_o
);

    // -------------------------------------------------------------------------
    // Shared Simulated DDR Memory (32-bit Words, Little-Endian Byte Order)
    // -------------------------------------------------------------------------

    logic [31 : 0] ddr_mem [0 : MEM_WORDS - 1];


    // -------------------------------------------------------------------------
    // Random Backpressure Generation (waitrequest)
    // -------------------------------------------------------------------------

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            avs_rd_waitrequest_o <= 1'b0;
            avs_wr_waitrequest_o <= 1'b0;
        end
        else if ( rand_stall_en_i ) begin
            avs_rd_waitrequest_o <= ( ( $urandom() % 4 ) == 0 );
            avs_wr_waitrequest_o <= ( ( $urandom() % 4 ) == 0 );
        end
        else begin
            avs_rd_waitrequest_o <= 1'b0;
            avs_wr_waitrequest_o <= 1'b0;
        end
    end


    // -------------------------------------------------------------------------
    // Pipelined Burst Read Handler
    // -------------------------------------------------------------------------

    typedef struct {
        int word_addr;
        int burst_len;
    } rd_req_t;

    rd_req_t rd_q [$];
    int      cur_rd_addr;
    int      cur_rd_rem;

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        rd_req_t req;

        if ( !rst_n_i ) begin
            rd_q.delete();
            cur_rd_addr            <= 0;
            cur_rd_rem             <= 0;
            avs_rd_readdatavalid_o <= 1'b0;
            avs_rd_readdata_o      <= 32'd0;
        end
        else begin
            // Accept incoming Avalon-MM read burst request
            if ( avs_rd_read_i && !avs_rd_waitrequest_o ) begin
                req.word_addr = avs_rd_address_i >> 2;
                req.burst_len = avs_rd_burstcount_i;
                rd_q.push_back( req );
            end

            // Return 1 word per cycle from active burst
            avs_rd_readdatavalid_o <= 1'b0;

            if ( cur_rd_rem > 0 ) begin
                avs_rd_readdatavalid_o <= 1'b1;
                avs_rd_readdata_o      <= ddr_mem[cur_rd_addr];
                cur_rd_addr            <= cur_rd_addr + 1;
                cur_rd_rem             <= cur_rd_rem  - 1;
            end
            else if ( rd_q.size() > 0 ) begin
                req                    = rd_q.pop_front();
                avs_rd_readdatavalid_o <= 1'b1;
                avs_rd_readdata_o      <= ddr_mem[req.word_addr];
                cur_rd_addr            <= req.word_addr + 1;
                cur_rd_rem             <= req.burst_len - 1;
            end
        end
    end


    // -------------------------------------------------------------------------
    // Burst Write Handler
    // -------------------------------------------------------------------------

    always_ff @( posedge clk_i ) begin
        if ( avs_wr_write_i && !avs_wr_waitrequest_o ) begin
            int waddr;
            waddr = avs_wr_address_i >> 2;

            if ( avs_wr_byteenable_i[0] ) ddr_mem[waddr][ 7 :  0] <= avs_wr_writedata_i[ 7 :  0];
            if ( avs_wr_byteenable_i[1] ) ddr_mem[waddr][15 :  8] <= avs_wr_writedata_i[15 :  8];
            if ( avs_wr_byteenable_i[2] ) ddr_mem[waddr][23 : 16] <= avs_wr_writedata_i[23 : 16];
            if ( avs_wr_byteenable_i[3] ) ddr_mem[waddr][31 : 24] <= avs_wr_writedata_i[31 : 24];
        end
    end


    // -------------------------------------------------------------------------
    // Helper Functions for Testbench Direct Byte Access
    // -------------------------------------------------------------------------

    function automatic byte unsigned read_byte( input int byte_addr );
        int waddr;
        int lane;
        begin
            waddr = byte_addr >> 2;
            lane  = byte_addr & 3;
            return ddr_mem[waddr][lane * 8 +: 8];
        end
    endfunction

endmodule
