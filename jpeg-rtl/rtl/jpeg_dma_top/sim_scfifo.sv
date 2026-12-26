// =============================================================================
// Module      : scfifo (Simulation-Only Behavioral Model)
// Description : Behavioral FWFT (lpm_showahead = "ON") replacement for Intel
//               Quartus scfifo primitive so lib/xlib_xyz_fifo.v simulates
//               unmodified in standalone QuestaSim.
//               NOTE: Do NOT include this file in Quartus synthesis!
// =============================================================================

module scfifo #(
    parameter string add_ram_output_register = "ON",
    parameter string intended_device_family  = "Cyclone V",
    parameter        lpm_numwords            = 256,
    parameter string lpm_showahead           = "ON",
    parameter string lpm_type                = "scfifo",
    parameter        lpm_width               = 32,
    parameter        lpm_widthu              = 8,
    parameter string overflow_checking       = "OFF",
    parameter string underflow_checking      = "OFF",
    parameter string use_eab                 = "ON"
) (
    input  logic                      clock,
    input  logic                      aclr,
    input  logic                      sclr,
    input  logic                      wrreq,
    input  logic                      rdreq,
    input  logic [lpm_width - 1 : 0]  data,
    output logic [lpm_width - 1 : 0]  q,
    output logic [lpm_widthu - 1 : 0] usedw,
    output logic                      full,
    output logic                      empty,
    output logic                      almost_empty,
    output logic                      almost_full
);

    logic [lpm_width - 1 : 0]  mem [0 : lpm_numwords - 1];
    logic [lpm_widthu - 1 : 0] wr_ptr;
    logic [lpm_widthu - 1 : 0] rd_ptr;
    logic [lpm_widthu : 0]     cnt;

    wire do_wr = wrreq && !full;
    wire do_rd = rdreq && !empty;

    assign full         = ( cnt == ( lpm_widthu + 1 )'( lpm_numwords ) );
    assign empty        = ( cnt == '0 );
    assign usedw        = cnt[lpm_widthu - 1 : 0];
    assign q            = mem[rd_ptr];
    assign almost_empty = ( cnt <= 2 );
    assign almost_full  = ( cnt >= ( lpm_numwords - 2 ) );

    always_ff @( posedge clock or posedge aclr ) begin
        if ( aclr ) begin
            wr_ptr <= '0;
            rd_ptr <= '0;
            cnt    <= '0;
        end
        else if ( sclr ) begin
            wr_ptr <= '0;
            rd_ptr <= '0;
            cnt    <= '0;
        end
        else begin
            if ( do_wr ) begin
                mem[wr_ptr] <= data;
                wr_ptr      <= wr_ptr + 1'b1;
            end

            if ( do_rd ) begin
                rd_ptr <= rd_ptr + 1'b1;
            end

            case ( { do_wr, do_rd } )
                2'b10   : cnt <= cnt + 1'b1;
                2'b01   : cnt <= cnt - 1'b1;
                default : cnt <= cnt;
            endcase
        end
    end

endmodule
