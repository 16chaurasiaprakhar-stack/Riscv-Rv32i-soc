`timescale 1ns / 1ps

module tb_arch_test;

    // 2MB unified dual-port synchronous RAM (0x8000_0000 .. 0x801F_FFFF)
    // (bgeu-01/bltu-01 are ~306KB and jal-01 is ~1.72MB for +/-1MB offsets)
    localparam integer RAM_WORDS = 524288;
    localparam [31:0]  RAM_BASE  = 32'h8000_0000;

    reg         clk;
    reg         rst_n;

    // Instruction memory port
    wire [31:0] imem_addr;
    reg  [31:0] imem_inst;

    // Data memory / Wishbone port
    wire [31:0] dmem_addr;
    wire [31:0] dmem_wdata;
    wire [3:0]  dmem_sel;
    wire        dmem_we;
    wire        dmem_re;
    wire [2:0]  dmem_funct3;
    wire        dmem_misaligned;
    wire [31:0] dmem_rdata;
    wire        dmem_ack;
    wire        dmem_err;

    // Retirement probe
    wire        retire_valid;
    wire        retire_reg_write;
    wire [31:0] retire_pc;
    wire [31:0] retire_inst;
    wire [4:0]  retire_rd;
    wire [31:0] retire_wdata;

    // Unified 2MB RAM array
    reg [31:0] mem [0:RAM_WORDS-1];

    // Wishbone decode signals
    wire        wb_cyc = dmem_we || dmem_re;
    wire        wb_stb = dmem_we || dmem_re;
    wire        sel_ram   = (dmem_addr[31:21] == 11'h400);
    wire        sel_clint = (dmem_addr[31:4]  == 28'hF000000);

    reg         ram_ack;
    reg  [31:0] ram_rdata;
    wire        ram_active = rst_n && wb_cyc && wb_stb && sel_ram && !ram_ack;

    wire [31:0] clint_rdata;
    wire        clint_ack;
    wire        clint_timer_irq;

    assign dmem_err   = (wb_cyc && wb_stb) && !(sel_ram || sel_clint);
    assign dmem_ack   = sel_ram ? ram_ack   : (sel_clint ? clint_ack   : 1'b0);
    assign dmem_rdata = sel_ram ? ram_rdata : (sel_clint ? clint_rdata : 32'd0);

    // Core instance
    rv32i_core #(
        .RESET_PC (32'h8000_0000)
    ) u_core (
        .clk               (clk),
        .rst_n             (rst_n),
        .imem_addr_o       (imem_addr),
        .imem_inst_i       (imem_inst),
        .dmem_addr_o       (dmem_addr),
        .dmem_wdata_o      (dmem_wdata),
        .dmem_sel_o        (dmem_sel),
        .dmem_we_o         (dmem_we),
        .dmem_re_o         (dmem_re),
        .dmem_funct3_o     (dmem_funct3),
        .dmem_misaligned_o (dmem_misaligned),
        .dmem_rdata_i      (dmem_rdata),
        .dmem_ack_i        (dmem_ack),
        .dmem_err_i        (dmem_err),
        .timer_irq_i       (clint_timer_irq),
        .ext_irq_i         (1'b0),
        .retire_valid_o    (retire_valid),
        .retire_reg_write_o(retire_reg_write),
        .retire_pc_o       (retire_pc),
        .retire_inst_o     (retire_inst),
        .retire_rd_o       (retire_rd),
        .retire_wdata_o    (retire_wdata)
    );

    // CLINT instance (0xF000_0000 .. 0xF000_000F)
    clint u_clint (
        .clk         (clk),
        .rst_n       (rst_n),
        .wb_adr_i    (dmem_addr),
        .wb_dat_i    (dmem_wdata),
        .wb_sel_i    (dmem_sel),
        .wb_we_i     (dmem_we),
        .wb_stb_i    (wb_stb && sel_clint),
        .wb_cyc_i    (wb_cyc && sel_clint),
        .wb_dat_o    (clint_rdata),
        .wb_ack_o    (clint_ack),
        .timer_irq_o (clint_timer_irq)
    );

    // Port 1: 1-cycle synchronous instruction fetch (matches sram_openram_1kb)
    always @(posedge clk) begin
        if (imem_addr[31:21] == 11'h400) begin
            imem_inst <= mem[imem_addr[20:2]];
        end else begin
            imem_inst <= 32'h00000000;
        end
    end

    // Port 0: 1-cycle synchronous Wishbone data read/write
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ram_ack   <= 1'b0;
            ram_rdata <= 32'd0;
        end else begin
            ram_ack <= ram_active;
            if (ram_active) begin
                if (dmem_we) begin
                    if (dmem_sel[0]) mem[dmem_addr[20:2]][ 7: 0] <= dmem_wdata[ 7: 0];
                    if (dmem_sel[1]) mem[dmem_addr[20:2]][15: 8] <= dmem_wdata[15: 8];
                    if (dmem_sel[2]) mem[dmem_addr[20:2]][23:16] <= dmem_wdata[23:16];
                    if (dmem_sel[3]) mem[dmem_addr[20:2]][31:24] <= dmem_wdata[31:24];
                end else begin
                    ram_rdata <= mem[dmem_addr[20:2]];
                end
            end
        end
    end

    // Clock generation (100 MHz nominal)
    initial clk = 1'b0;
    always #5 clk = ~clk;

    // Plusarg configuration & execution control
    reg [4095:0] mem_hex_path;
    reg [4095:0] sig_out_path;
    reg [31:0]   tohost_addr;
    reg [31:0]   sig_start;
    reg [31:0]   sig_end;
    integer      max_cycles;
    integer      cycles;
    integer      retire_cnt;
    integer      idx;
    integer      sig_fd;
    integer      sig_words;
    reg [31:0]   sig_addr;
    reg          has_mem_hex;
    reg          has_tohost;
    reg          has_sig_start;
    reg          has_sig_end;
    reg          has_sig_out;

    initial begin
        rst_n       = 1'b0;
        imem_inst   = 32'h00000013;
        cycles      = 0;
        retire_cnt  = 0;
        max_cycles  = 500000;
        tohost_addr = 32'h00000000;
        sig_start   = 32'h00000000;
        sig_end     = 32'h00000000;

        for (idx = 0; idx < RAM_WORDS; idx = idx + 1) begin
            mem[idx] = 32'd0;
        end

        has_mem_hex   = $value$plusargs("MEM_HEX=%s", mem_hex_path);
        has_tohost    = $value$plusargs("TOHOST_ADDR=%h", tohost_addr);
        has_sig_start = $value$plusargs("SIG_START=%h", sig_start);
        has_sig_end   = $value$plusargs("SIG_END=%h", sig_end);
        has_sig_out   = $value$plusargs("SIG_OUT=%s", sig_out_path);
        if (!$value$plusargs("MAX_CYCLES=%d", max_cycles)) begin
            max_cycles = 500000;
        end

        if (!has_mem_hex || !has_tohost) begin
            $display("[ARCH_TEST_ERROR] Missing required plusargs: +MEM_HEX= +TOHOST_ADDR=");
            $fatal(1);
        end

        $readmemh(mem_hex_path, mem);

        #15 rst_n = 1'b1;
    end

    always @(posedge clk) begin
        if (rst_n) begin
            cycles <= cycles + 1;
            if (retire_valid) begin
                retire_cnt <= retire_cnt + 1;
            end

            // Detect completed Wishbone write of non-zero value to TOHOST_ADDR
            if (ram_ack && dmem_we &&
                (tohost_addr[31:21] == 11'h400) &&
                (dmem_addr == {tohost_addr[31:2], 2'b00}) &&
                (mem[tohost_addr[20:2]] != 32'd0)) begin

                if (has_sig_out && has_sig_start && has_sig_end) begin
                    if (sig_start < RAM_BASE || sig_end < sig_start || sig_end > (RAM_BASE + 32'h0020_0000)) begin
                        $display("[ARCH_TEST_ERROR] Invalid signature range [0x%08h, 0x%08h)",
                                 sig_start, sig_end);
                        $fatal(1);
                    end

                    sig_fd = $fopen(sig_out_path, "w");
                    if (sig_fd == 0) begin
                        $display("[ARCH_TEST_ERROR] Failed to open +SIG_OUT file: %0s", sig_out_path);
                        $fatal(1);
                    end

                    sig_words = 0;
                    for (sig_addr = {sig_start[31:2], 2'b00};
                         sig_addr < {sig_end[31:2], 2'b00};
                         sig_addr = sig_addr + 32'd4) begin
                        $fwrite(sig_fd, "%08x\n", mem[sig_addr[20:2]]);
                        sig_words = sig_words + 1;
                    end
                    $fclose(sig_fd);
                end else begin
                    sig_words = 0;
                end

                $display("[ARCH_TEST_HALT] tohost=0x%08h cycles=%0d retired=%0d sig_words=%0d",
                         mem[tohost_addr[20:2]], cycles, retire_cnt, sig_words);
                $finish;
            end

            if (cycles >= max_cycles) begin
                $display("[ARCH_TEST_TIMEOUT] Exceeded %0d cycles (pc=0x%08h retired=%0d)",
                         max_cycles, retire_pc, retire_cnt);
                $fatal(1);
            end
        end
    end

endmodule
