// =============================================================================
// Module      : tb_jpeg_dma_top
// Description : Full SoC-level Testbench for jpeg_dma_top (HPS CSR + Read DMA
//               + JPEG 4:2:2 Core + Write DMA + Simulated Avalon-MM DDR).
//
//               Test flow:
//                 1. Load Python 64x64 YCbCr 4:2:2 image directly into DDR at
//                    SRC_ADDR = 0x0000_1000.
//                 2. Act as HPS CPU over Avalon-MM CSR: configure SRC_ADDR,
//                    SRC_LEN, DST_ADDR, BURST_CFG, enable IRQ, write START.
//                 3. Wait for irq_o, read JPEG_BYTES & CYCLE_CNT from CSR,
//                    clear STATUS.DONE (W1C).
//                 4. Read compressed JPEG out of DDR at DST_ADDR, write
//                    dma_rtl_out.jpg, and verify 0-byte diff vs Python ref_out.jpg.
//                 5. Repeat Frame 2 with random DDR waitrequest stalls and a
//                    different DST_ADDR = 0x0002_0000!
// =============================================================================

`timescale 1ns / 1ps

module tb_jpeg_dma_top;

    // -------------------------------------------------------------------------
    // Parameters
    // -------------------------------------------------------------------------

    localparam int IMG_WIDTH   = 64;
    localparam int IMG_HEIGHT  = 64;
    localparam int AW          = 32;
    localparam int BL          = 3;
    localparam int TOTAL_WORDS = ( IMG_WIDTH / 2 ) * IMG_HEIGHT;
    localparam int SRC_BYTES   = TOTAL_WORDS * 4;

    // CSR Word Addresses
    localparam logic [3 : 0] CSR_CTRL       = 4'h0;
    localparam logic [3 : 0] CSR_STATUS     = 4'h1;
    localparam logic [3 : 0] CSR_SRC_ADDR   = 4'h2;
    localparam logic [3 : 0] CSR_SRC_LEN    = 4'h3;
    localparam logic [3 : 0] CSR_DST_ADDR   = 4'h4;
    localparam logic [3 : 0] CSR_BURST_CFG  = 4'h5;
    localparam logic [3 : 0] CSR_IMG_INFO   = 4'h6;
    localparam logic [3 : 0] CSR_JPEG_BYTES = 4'h7;
    localparam logic [3 : 0] CSR_CYCLE_CNT  = 4'h8;
    localparam logic [3 : 0] CSR_VERSION    = 4'h9;
    localparam logic [3 : 0] CSR_IMG_SIZE   = 4'hA;


    // -------------------------------------------------------------------------
    // Signals
    // -------------------------------------------------------------------------

    logic            clk;
    logic            rst_n;
    logic            ddr_rand_stall;

    // Avalon-MM CSR Slave
    logic [3 : 0]    csr_address;
    logic            csr_write;
    logic [31 : 0]   csr_writedata;
    logic            csr_read;
    logic [31 : 0]   csr_readdata;
    logic            csr_readdatavalid;
    logic            csr_waitrequest;
    logic            irq;

    // Avalon-MM Read Master <-> DDR Slave
    logic [AW - 1:0] rd_address;
    logic            rd_read;
    logic [BL : 0]   rd_burstcount;
    logic [31 : 0]   rd_readdata;
    logic            rd_readdatavalid;
    logic            rd_waitrequest;

    // Avalon-MM Write Master <-> DDR Slave
    logic [AW - 1:0] wr_address;
    logic            wr_write;
    logic [BL : 0]   wr_burstcount;
    logic [31 : 0]   wr_writedata;
    logic [3 : 0]    wr_byteenable;
    logic            wr_waitrequest;


    // -------------------------------------------------------------------------
    // DUT & Simulated DDR Instantiation
    // -------------------------------------------------------------------------

    jpeg_dma_top #(
        .IMG_WIDTH  ( IMG_WIDTH  ),
        .IMG_HEIGHT ( IMG_HEIGHT ),
        .AW         ( AW         ),
        .BL         ( BL         )
    ) u_dut (
        .clk_i                   ( clk               ),
        .rst_n_i                 ( rst_n             ),

        .avs_csr_address_i       ( csr_address       ),
        .avs_csr_write_i         ( csr_write         ),
        .avs_csr_writedata_i     ( csr_writedata     ),
        .avs_csr_read_i          ( csr_read          ),
        .avs_csr_readdata_o      ( csr_readdata      ),
        .avs_csr_readdatavalid_o ( csr_readdatavalid ),
        .avs_csr_waitrequest_o   ( csr_waitrequest   ),
        .irq_o                   ( irq               ),

        .avm_rd_address_o        ( rd_address        ),
        .avm_rd_read_o           ( rd_read           ),
        .avm_rd_burstcount_o     ( rd_burstcount     ),
        .avm_rd_readdata_i       ( rd_readdata       ),
        .avm_rd_readdatavalid_i  ( rd_readdatavalid  ),
        .avm_rd_waitrequest_i    ( rd_waitrequest    ),

        .avm_wr_address_o        ( wr_address        ),
        .avm_wr_write_o          ( wr_write          ),
        .avm_wr_burstcount_o     ( wr_burstcount     ),
        .avm_wr_writedata_o      ( wr_writedata      ),
        .avm_wr_byteenable_o     ( wr_byteenable     ),
        .avm_wr_waitrequest_i    ( wr_waitrequest    )
    );

    avalon_mm_ddr_sim #(
        .AW        ( AW    ),
        .BL        ( BL    ),
        .MEM_WORDS ( 65536 )
    ) u_ddr (
        .clk_i                  ( clk              ),
        .rst_n_i                ( rst_n            ),
        .rand_stall_en_i        ( ddr_rand_stall   ),

        .avs_rd_address_i       ( rd_address       ),
        .avs_rd_read_i          ( rd_read          ),
        .avs_rd_burstcount_i    ( rd_burstcount    ),
        .avs_rd_readdata_o      ( rd_readdata      ),
        .avs_rd_readdatavalid_o ( rd_readdatavalid ),
        .avs_rd_waitrequest_o   ( rd_waitrequest   ),

        .avs_wr_address_i       ( wr_address       ),
        .avs_wr_write_i         ( wr_write         ),
        .avs_wr_burstcount_i    ( wr_burstcount    ),
        .avs_wr_writedata_i     ( wr_writedata     ),
        .avs_wr_byteenable_i    ( wr_byteenable    ),
        .avs_wr_waitrequest_o   ( wr_waitrequest   )
    );


    // -------------------------------------------------------------------------
    // Clock Generation (100 MHz)
    // -------------------------------------------------------------------------

    initial clk = 1'b0;
    always #5 clk = ~clk;


    // -------------------------------------------------------------------------
    // Reference Buffers & Counters
    // -------------------------------------------------------------------------

    logic [31 : 0] yuv_img_buf [0 : TOTAL_WORDS - 1];
    byte unsigned  ref_jpg [$];
    int            total_errors;


    // -------------------------------------------------------------------------
    // HPS Avalon-MM CSR Access Tasks
    // -------------------------------------------------------------------------

    task automatic csr_wr( input logic [3 : 0] addr, input logic [31 : 0] data );
        begin
            @( negedge clk );
            csr_address   = addr;
            csr_writedata = data;
            csr_write     = 1'b1;
            @( posedge clk );
            while ( csr_waitrequest ) @( posedge clk );
            @( negedge clk );
            csr_write     = 1'b0;
        end
    endtask

    task automatic csr_rd( input logic [3 : 0] addr, output logic [31 : 0] data );
        begin
            @( negedge clk );
            csr_address = addr;
            csr_read    = 1'b1;
            @( posedge clk );
            while ( csr_waitrequest ) @( posedge clk );
            @( negedge clk );
            csr_read    = 1'b0;

            @( posedge clk );
            while ( !csr_readdatavalid ) @( posedge clk );
            data = csr_readdata;
        end
    endtask


    // -------------------------------------------------------------------------
    // Load Golden Reference JPEG & Populate Simulated DDR
    // -------------------------------------------------------------------------

    task automatic load_ref_jpg( input string path );
        int fd, c;
        begin
            ref_jpg.delete();
            fd = $fopen( path, "rb" );
            if ( fd == 0 ) $fatal( 1, "[ERROR] Cannot open %s", path );

            c = $fgetc( fd );
            while ( c != -1 ) begin
                ref_jpg.push_back( byte'( c ) );
                c = $fgetc( fd );
            end
            $fclose( fd );
            $display( "[INFO] Loaded reference JPEG (%0d bytes) from %s", ref_jpg.size(), path );
        end
    endtask

    task automatic load_yuv_to_ddr( input logic [31 : 0] base_addr );
        int i;
        int wbase;
        begin
            wbase = base_addr >> 2;
            for ( i = 0; i < TOTAL_WORDS; i = i + 1 ) begin
                u_ddr.ddr_mem[wbase + i] = yuv_img_buf[i];
            end
            $display( "[INFO] Loaded %0d YCbCr 4:2:2 words (%0d bytes) into DDR @ 0x%08X",
                      TOTAL_WORDS, SRC_BYTES, base_addr );
        end
    endtask


    // -------------------------------------------------------------------------
    // Run One Complete HPS-Driven DMA JPEG Frame & Verify DDR Output
    // -------------------------------------------------------------------------

    task automatic run_dma_frame(
        input string         frame_name,
        input logic [31 : 0] src_addr,
        input logic [31 : 0] dst_addr,
        input logic [3 : 0]  rd_burst,
        input logic [3 : 0]  wr_burst,
        input bit            enable_ddr_stalls,
        input bit            save_jpg_file
    );
        logic [31 : 0] jpg_len;
        logic [31 : 0] cyc_cnt;
        logic [31 : 0] status_val;
        byte unsigned  got_b;
        int            i, fd, frame_errors;
        begin
            frame_errors   = 0;
            ddr_rand_stall = enable_ddr_stalls;

            $display( "[INFO] Starting %s (src=0x%08X, dst=0x%08X, rd_bst=%0d, wr_bst=%0d, ddr_stalls=%0d) ...",
                      frame_name, src_addr, dst_addr, rd_burst, wr_burst, enable_ddr_stalls );

            // HPS configures DMA & starts compression with IRQ enabled
            csr_wr( CSR_SRC_ADDR,  src_addr );
            csr_wr( CSR_SRC_LEN,   SRC_BYTES );
            csr_wr( CSR_DST_ADDR,  dst_addr );
            csr_wr( CSR_BURST_CFG, { 20'd0, wr_burst, 4'd0, rd_burst } );
            csr_wr( CSR_CTRL,      32'h0000_0005 ); // IRQ_EN (bit2) | START (bit0)

            // Wait for hardware interrupt
            @( posedge irq );
            @( posedge clk );

            // HPS reads status, exact JPEG byte count, and cycle count
            csr_rd( CSR_STATUS,     status_val );
            csr_rd( CSR_JPEG_BYTES, jpg_len    );
            csr_rd( CSR_CYCLE_CNT,  cyc_cnt    );

            // Clear sticky DONE flag (W1C) -> IRQ deasserts
            csr_wr( CSR_STATUS, 32'h0000_0002 );

            $display( "[INFO] %s IRQ received! status=0x%08X, jpeg_bytes=%0d, cycles=%0d",
                      frame_name, status_val, jpg_len, cyc_cnt );

            if ( jpg_len !== ref_jpg.size() ) begin
                $display( "[FAIL] %s : JPEG length mismatch! CSR=%0d, REF=%0d",
                          frame_name, jpg_len, ref_jpg.size() );
                frame_errors = frame_errors + 1;
            end

            if ( save_jpg_file ) begin
                fd = $fopen( "rtl/jpeg_dma_top/dma_rtl_out.jpg", "wb" );
                for ( i = 0; i < int'( jpg_len ); i = i + 1 ) begin
                    got_b = u_ddr.read_byte( int'( dst_addr ) + i );
                    $fwrite( fd, "%c", got_b );
                end
                $fclose( fd );
                $display( "[INFO] Saved DDR JPEG output -> rtl/jpeg_dma_top/dma_rtl_out.jpg" );
            end

            // Compare every single byte in DDR against Python reference JPEG
            for ( i = 0; i < ref_jpg.size(); i = i + 1 ) begin
                got_b = u_ddr.read_byte( int'( dst_addr ) + i );
                if ( got_b !== ref_jpg[i] ) begin
                    frame_errors = frame_errors + 1;
                    if ( frame_errors <= 10 ) begin
                        $display( "[FAIL] %s DDR byte[%0d] : GOT=0x%02X | REF=0x%02X",
                                  frame_name, i, got_b, ref_jpg[i] );
                    end
                end
            end

            total_errors = total_errors + frame_errors;
            $display( "[INFO] Finished %s : verified=%0d bytes in DDR, errors=%0d",
                      frame_name, ref_jpg.size(), frame_errors );
        end
    endtask


    // -------------------------------------------------------------------------
    // Main Test Sequence
    // -------------------------------------------------------------------------

    initial begin
        logic [31 : 0] ver_id, img_info;

        rst_n          = 1'b0;
        ddr_rand_stall = 1'b0;
        csr_address    = 4'd0;
        csr_write      = 1'b0;
        csr_writedata  = 32'd0;
        csr_read       = 1'b0;
        total_errors   = 0;

        $readmemh( "rtl/jpeg_top/golden_64/golden_vectors/01_ycbcr422_in.hex", yuv_img_buf );
        load_ref_jpg( "rtl/jpeg_top/golden_64/ref_out.jpg" );

        repeat ( 5 ) @( posedge clk );
        @( negedge clk );
        rst_n = 1'b1;
        repeat ( 4 ) @( posedge clk );

        // Sanity check HPS CSR read-only ID & resolution registers
        csr_rd( CSR_VERSION,  ver_id   );
        csr_rd( CSR_IMG_INFO, img_info );
        $display( "[INFO] CSR VERSION = 0x%08X, IMG_INFO = %0dx%0d",
                  ver_id, img_info[15 : 0], img_info[31 : 16] );

        // Pre-load input frame into simulated DDR
        load_yuv_to_ddr( 32'h0000_1000 );

        // Frame 1 : Full-speed DDR (burst=8) -> write JPEG to 0x0001_0000
        run_dma_frame( "Frame_1_DMA_FullSpeed", 32'h0000_1000, 32'h0001_0000, 4'd8, 4'd8, 1'b0, 1'b1 );

        // Frame 2 : Random DDR waitrequest stalls (burst=4) -> write JPEG to 0x0002_0000
        run_dma_frame( "Frame_2_DMA_RandStall", 32'h0000_1000, 32'h0002_0000, 4'd4, 4'd4, 1'b1, 1'b0 );

        // Frame 3 : Dynamic smaller resolution (32x24 on 64x64 max DUT) -> verify SOF0 header & EOI
        begin
            logic [31 : 0] sz_rd, st_val, jpg_len3, cyc3;
            logic [7 : 0]  b_soi0, b_soi1, b_eoi0, b_eoi1, b_h_hi, b_h_lo, b_w_hi, b_w_lo;

            ddr_rand_stall = 1'b0;
            csr_wr( CSR_CTRL, 32'h0000_0002 ); // soft reset
            repeat ( 4 ) @( posedge clk );
            csr_wr( CSR_CTRL, 32'h0000_0004 ); // release reset, irq_en=1, yuv_order=0

            csr_wr( CSR_IMG_SIZE,  { 16'd24, 16'd32 } );
            csr_rd( CSR_IMG_SIZE,  sz_rd );
            csr_wr( CSR_SRC_ADDR,  32'h0000_1000 );
            csr_wr( CSR_SRC_LEN,   32'( 32 * 24 * 2 ) );
            csr_wr( CSR_DST_ADDR,  32'h0003_0000 );
            csr_wr( CSR_BURST_CFG, { 16'd0, 8'd8, 8'd8 } );
            csr_wr( CSR_CTRL,      32'h0000_0005 ); // START + IRQ_EN

            wait ( irq === 1'b1 );
            @( posedge clk );
            csr_rd( CSR_STATUS,     st_val   );
            csr_rd( CSR_JPEG_BYTES, jpg_len3 );
            csr_rd( CSR_CYCLE_CNT,  cyc3     );
            csr_wr( CSR_STATUS,     32'h0000_0002 );

            b_soi0 = u_ddr.read_byte( 32'h0003_0000 + 0 );
            b_soi1 = u_ddr.read_byte( 32'h0003_0000 + 1 );
            b_h_hi = u_ddr.read_byte( 32'h0003_0000 + 163 );
            b_h_lo = u_ddr.read_byte( 32'h0003_0000 + 164 );
            b_w_hi = u_ddr.read_byte( 32'h0003_0000 + 165 );
            b_w_lo = u_ddr.read_byte( 32'h0003_0000 + 166 );
            b_eoi0 = u_ddr.read_byte( 32'h0003_0000 + int'( jpg_len3 ) - 2 );
            b_eoi1 = u_ddr.read_byte( 32'h0003_0000 + int'( jpg_len3 ) - 1 );

            $display( "[INFO] Frame_3_Dyn_32x24 : IMG_SIZE=0x%08X status=0x%08X bytes=%0d cycles=%0d SOI=%02X%02X SOF0=%0dx%0d EOI=%02X%02X",
                      sz_rd, st_val, jpg_len3, cyc3, b_soi0, b_soi1,
                      { b_w_hi, b_w_lo }, { b_h_hi, b_h_lo }, b_eoi0, b_eoi1 );

            if ( sz_rd !== { 16'd24, 16'd32 } ||
                 b_soi0 !== 8'hFF || b_soi1 !== 8'hD8 ||
                 b_eoi0 !== 8'hFF || b_eoi1 !== 8'hD9 ||
                 { b_w_hi, b_w_lo } !== 16'd32 || { b_h_hi, b_h_lo } !== 16'd24 ) begin
                $display( "[FAIL] Frame_3_Dyn_32x24 header/size verification failed!" );
                total_errors = total_errors + 1;
            end
        end

        repeat ( 20 ) @( posedge clk );

        $display( "==================================================================" );
        if ( total_errors == 0 ) begin
            $display( "[PASS] FULL DMA + CSR + JPEG VERIFICATION PASSED! (0 byte diff in DDR)" );
        end
        else begin
            $display( "[FAIL] DMA VERIFICATION FAILED! Total errors = %0d", total_errors );
        end
        $display( "==================================================================" );

        $finish;
    end

endmodule
