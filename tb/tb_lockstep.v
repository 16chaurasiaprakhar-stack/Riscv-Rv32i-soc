`timescale 1ns / 1ps
`include "rv32i_defs.vh"

module sim_wb_intercon #(
    parameter [31:0] IMEM_BASE  = 32'h0000_0000,
    parameter [31:0] IMEM_BYTES = 32'h0001_0000,
    parameter [31:0] DMEM_BASE  = 32'h0001_0000,
    parameter [31:0] DMEM_BYTES = 32'h0001_0000,
    parameter [31:0] CLINT_BASE = 32'hF000_0000,
    parameter [31:0] CLINT_BYTES= 32'h0000_0010
) (
    // Master Port (from Core)
    input  wire [31:0] m_wb_adr_i,
    input  wire [31:0] m_wb_dat_i,
    input  wire [3:0]  m_wb_sel_i,
    input  wire        m_wb_we_i,
    input  wire        m_wb_stb_i,
    input  wire        m_wb_cyc_i,
    output reg  [31:0] m_wb_dat_o,
    output reg         m_wb_ack_o,
    output wire        m_wb_err_o,

    // Slave 0: Instruction Memory (RO for .rodata)
    output wire [31:0] s0_wb_adr_o,
    output wire [31:0] s0_wb_dat_o,
    output wire [3:0]  s0_wb_sel_o,
    output wire        s0_wb_we_o,
    output reg         s0_wb_stb_o,
    output reg         s0_wb_cyc_o,
    input  wire [31:0] s0_wb_dat_i,
    input  wire        s0_wb_ack_i,

    // Slave 1: Data Memory (RW)
    output wire [31:0] s1_wb_adr_o,
    output wire [31:0] s1_wb_dat_o,
    output wire [3:0]  s1_wb_sel_o,
    output wire        s1_wb_we_o,
    output reg         s1_wb_stb_o,
    output reg         s1_wb_cyc_o,
    input  wire [31:0] s1_wb_dat_i,
    input  wire        s1_wb_ack_i,

    // Slave 2: CLINT
    output wire [31:0] s2_wb_adr_o,
    output wire [31:0] s2_wb_dat_o,
    output wire [3:0]  s2_wb_sel_o,
    output wire        s2_wb_we_o,
    output reg         s2_wb_stb_o,
    output reg         s2_wb_cyc_o,
    input  wire [31:0] s2_wb_dat_i,
    input  wire        s2_wb_ack_i
);

    assign s0_wb_adr_o = m_wb_adr_i;
    assign s0_wb_dat_o = m_wb_dat_i;
    assign s0_wb_sel_o = m_wb_sel_i;
    assign s0_wb_we_o  = m_wb_we_i;

    assign s1_wb_adr_o = m_wb_adr_i;
    assign s1_wb_dat_o = m_wb_dat_i;
    assign s1_wb_sel_o = m_wb_sel_i;
    assign s1_wb_we_o  = m_wb_we_i;

    assign s2_wb_adr_o = m_wb_adr_i;
    assign s2_wb_dat_o = m_wb_dat_i;
    assign s2_wb_sel_o = m_wb_sel_i;
    assign s2_wb_we_o  = m_wb_we_i;

    wire sel_s0 = (m_wb_adr_i >= IMEM_BASE)  && (m_wb_adr_i < (IMEM_BASE  + IMEM_BYTES));
    wire sel_s1 = (m_wb_adr_i >= DMEM_BASE)  && (m_wb_adr_i < (DMEM_BASE  + DMEM_BYTES));
    wire sel_s2 = (m_wb_adr_i >= CLINT_BASE) && (m_wb_adr_i < (CLINT_BASE + CLINT_BYTES));

    assign m_wb_err_o = (m_wb_cyc_i && m_wb_stb_i) && !(sel_s0 || sel_s1 || sel_s2);

    always @(*) begin
        s0_wb_stb_o = 1'b0;
        s0_wb_cyc_o = 1'b0;
        s1_wb_stb_o = 1'b0;
        s1_wb_cyc_o = 1'b0;
        s2_wb_stb_o = 1'b0;
        s2_wb_cyc_o = 1'b0;
        m_wb_dat_o  = 32'd0;
        m_wb_ack_o  = 1'b0;

        if (sel_s0) begin
            s0_wb_stb_o = m_wb_stb_i;
            s0_wb_cyc_o = m_wb_cyc_i;
            m_wb_dat_o  = s0_wb_dat_i;
            m_wb_ack_o  = s0_wb_ack_i;
        end else if (sel_s1) begin
            s1_wb_stb_o = m_wb_stb_i;
            s1_wb_cyc_o = m_wb_cyc_i;
            m_wb_dat_o  = s1_wb_dat_i;
            m_wb_ack_o  = s1_wb_ack_i;
        end else if (sel_s2) begin
            s2_wb_stb_o = m_wb_stb_i;
            s2_wb_cyc_o = m_wb_cyc_i;
            m_wb_dat_o  = s2_wb_dat_i;
            m_wb_ack_o  = s2_wb_ack_i;
        end
    end

endmodule

module tb_lockstep;

    localparam [31:0] IMEM_BASE  = 32'h8000_0000;
    localparam [31:0] IMEM_BYTES = 32'h0001_0000; // 64 KB
    localparam integer IMEM_WORDS = 16384;

    localparam [31:0] DMEM_BASE  = 32'h8001_0000;
    localparam [31:0] DMEM_BYTES = 32'h0001_0000; // 64 KB
    localparam integer DMEM_WORDS = 16384;

    reg clk;
    reg rst_n;

    // 1-cycle synchronous memories
    reg  [31:0] imem [0:IMEM_WORDS-1];
    reg  [31:0] dmem [0:DMEM_WORDS-1];

    wire [31:0] imem_addr;
    reg  [31:0] imem_inst;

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

    wire        wb_m_cyc = dmem_we || dmem_re;
    wire        wb_m_stb = dmem_we || dmem_re;

    // Slave 0: I-MEM (RO over data bus for .rodata)
    wire [31:0] s0_adr, s0_dat_w;
    wire [3:0]  s0_sel;
    wire        s0_we, s0_stb, s0_cyc;
    reg  [31:0] s0_dat_r;
    reg         s0_ack;
    reg         s0_busy;
    integer     s0_wait_cnt;

    // Slave 1: D-MEM (RW)
    wire [31:0] s1_adr, s1_dat_w;
    wire [3:0]  s1_sel;
    wire        s1_we, s1_stb, s1_cyc;
    reg  [31:0] s1_dat_r;
    reg         s1_ack;
    reg         s1_busy;
    integer     s1_wait_cnt;

    // Slave 2: Real CLINT
    wire [31:0] s2_adr, s2_dat_w, s2_dat_r;
    wire [3:0]  s2_sel;
    wire        s2_we, s2_stb, s2_cyc, s2_ack;
    wire        clint_timer_irq;

    // Retirement probe
    wire        retire_valid;
    wire        retire_reg_write;
    wire [31:0] retire_pc;
    wire [31:0] retire_inst;
    wire [4:0]  retire_rd;
    wire [31:0] retire_wdata;

    // Configuration plusargs
    reg [8*256-1:0] imem_hex_path;
    reg [8*256-1:0] dmem_hex_path;
    reg [8*256-1:0] trace_out_path;
    reg [8*64-1:0]  tohost_arg_str;
    reg [31:0]      tohost_addr;
    integer         max_cycles;
    integer         wait_states;

    integer trace_fd;
    reg     trace_enabled;
    integer cycle;

    // Tohost termination state
    reg        tohost_seen;
    reg [31:0] tohost_val;
    integer    tohost_wait_cnt;

    // F5 timer-interrupt latency tracking
    reg     prev_timer_pending;
    reg     irq_armed;
    integer irq_pend_cycle;
    reg     waiting_isr_retire;
    reg [31:0] isr_target_pc;
    integer isr_pend_cycle;
    integer isr_commit_cycle;

    integer f5_irq_count;
    integer f5_min_commit_lat;
    integer f5_max_commit_lat;
    integer f5_sum_commit_lat;
    integer f5_min_retire_lat;
    integer f5_max_retire_lat;
    integer f5_sum_retire_lat;

    // -------------------------------------------------------------------------
    // DUT: rv32i_core + clint + sim_wb_intercon + cov_monitor
    // -------------------------------------------------------------------------
    rv32i_core #(
        .RESET_PC(32'h8000_0000)
    ) u_core (
        .clk(clk),
        .rst_n(rst_n),

        .imem_addr_o(imem_addr),
        .imem_inst_i(imem_inst),

        .dmem_addr_o(dmem_addr),
        .dmem_wdata_o(dmem_wdata),
        .dmem_sel_o(dmem_sel),
        .dmem_we_o(dmem_we),
        .dmem_re_o(dmem_re),
        .dmem_funct3_o(dmem_funct3),
        .dmem_misaligned_o(dmem_misaligned),
        .dmem_rdata_i(dmem_rdata),
        .dmem_ack_i(dmem_ack),
        .dmem_err_i(dmem_err),

        .timer_irq_i(clint_timer_irq),
        .ext_irq_i(1'b0),

        .retire_valid_o(retire_valid),
        .retire_reg_write_o(retire_reg_write),
        .retire_pc_o(retire_pc),
        .retire_inst_o(retire_inst),
        .retire_rd_o(retire_rd),
        .retire_wdata_o(retire_wdata)
    );

    sim_wb_intercon #(
        .IMEM_BASE(IMEM_BASE),
        .IMEM_BYTES(IMEM_BYTES),
        .DMEM_BASE(DMEM_BASE),
        .DMEM_BYTES(DMEM_BYTES)
    ) u_intercon (
        .m_wb_adr_i(dmem_addr),
        .m_wb_dat_i(dmem_wdata),
        .m_wb_sel_i(dmem_sel),
        .m_wb_we_i(dmem_we),
        .m_wb_stb_i(wb_m_stb),
        .m_wb_cyc_i(wb_m_cyc),
        .m_wb_dat_o(dmem_rdata),
        .m_wb_ack_o(dmem_ack),
        .m_wb_err_o(dmem_err),

        .s0_wb_adr_o(s0_adr),
        .s0_wb_dat_o(s0_dat_w),
        .s0_wb_sel_o(s0_sel),
        .s0_wb_we_o(s0_we),
        .s0_wb_stb_o(s0_stb),
        .s0_wb_cyc_o(s0_cyc),
        .s0_wb_dat_i(s0_dat_r),
        .s0_wb_ack_i(s0_ack),

        .s1_wb_adr_o(s1_adr),
        .s1_wb_dat_o(s1_dat_w),
        .s1_wb_sel_o(s1_sel),
        .s1_wb_we_o(s1_we),
        .s1_wb_stb_o(s1_stb),
        .s1_wb_cyc_o(s1_cyc),
        .s1_wb_dat_i(s1_dat_r),
        .s1_wb_ack_i(s1_ack),

        .s2_wb_adr_o(s2_adr),
        .s2_wb_dat_o(s2_dat_w),
        .s2_wb_sel_o(s2_sel),
        .s2_wb_we_o(s2_we),
        .s2_wb_stb_o(s2_stb),
        .s2_wb_cyc_o(s2_cyc),
        .s2_wb_dat_i(s2_dat_r),
        .s2_wb_ack_i(s2_ack)
    );

    clint u_clint (
        .clk(clk),
        .rst_n(rst_n),
        .wb_adr_i(s2_adr),
        .wb_dat_i(s2_dat_w),
        .wb_sel_i(s2_sel),
        .wb_we_i(s2_we),
        .wb_stb_i(s2_stb),
        .wb_cyc_i(s2_cyc),
        .wb_dat_o(s2_dat_r),
        .wb_ack_o(s2_ack),
        .timer_irq_o(clint_timer_irq)
    );

    cov_monitor u_cov (
        .clk(clk),
        .rst_n(rst_n),
        .stall_id_ex_i(u_core.stall_id_ex),
        .stall_ex_mem_i(u_core.stall_ex_mem),
        .flush_id_ex_i(u_core.flush_id_ex),
        .flush_ex_mem_i(u_core.flush_ex_mem),
        .flush_mem_wb_i(u_core.flush_mem_wb),
        .mem_stall_i(u_core.mem_stall),
        .trap_flush_all_i(u_core.trap_flush_all),
        .load_use_hazard_i(u_core.u_hazard_unit.load_use_hazard),
        .id_trap_valid_i(u_core.id_trap_valid),
        .ex_valid_i(u_core.ex_valid),
        .ex_inst_i(u_core.ex_inst),
        .ex_alu_src_a_i(u_core.ex_alu_src_a),
        .ex_branch_i(u_core.ex_branch),
        .ex_jal_i(u_core.ex_jal),
        .ex_jalr_i(u_core.ex_jalr),
        .ex_csr_en_i(u_core.ex_csr_en),
        .ex_csr_is_imm_i(u_core.ex_csr_is_imm),
        .ex_funct3_i(u_core.ex_funct3),
        .forward_a_i(u_core.forward_a),
        .forward_b_i(u_core.forward_b),
        .ex_branch_taken_i(u_core.ex_branch_taken),
        .safe_branch_taken_i(u_core.safe_branch_taken),
        .safe_jal_i(u_core.safe_jal),
        .safe_jalr_i(u_core.safe_jalr),
        .ex_trap_valid_i(u_core.ex_trap_valid),
        .ex_inst_misaligned_i(u_core.ex_inst_misaligned),
        .mem_trap_valid_i(u_core.mem_trap_valid),
        .mem_load_misaligned_i(u_core.mem_load_misaligned),
        .mem_store_misaligned_i(u_core.mem_store_misaligned),
        .mem_load_access_fault_i(u_core.mem_load_access_fault),
        .mem_store_access_fault_i(u_core.mem_store_access_fault),
        .wb_valid_i(u_core.wb_valid),
        .wb_trap_valid_i(u_core.wb_trap_valid),
        .timer_irq_pending_i(u_core.timer_interrupt_pending),
        .commit_trap_valid_i(u_core.commit_trap_valid),
        .commit_trap_is_irq_i(u_core.commit_trap_is_interrupt),
        .commit_trap_cause_i(u_core.commit_trap_cause),
        .retire_valid_i(retire_valid),
        .retire_inst_i(retire_inst)
    );

    // -------------------------------------------------------------------------
    // Clock & Memory Initialization
    // -------------------------------------------------------------------------
    always #5 clk = ~clk;

    integer idx;
    initial begin
        clk = 1'b0;
        rst_n = 1'b0;
        imem_inst = 32'h00000013;

        for (idx = 0; idx < IMEM_WORDS; idx = idx + 1) imem[idx] = 32'd0;
        for (idx = 0; idx < DMEM_WORDS; idx = idx + 1) dmem[idx] = 32'd0;

        tohost_addr   = 32'h8001_FFF0;
        max_cycles    = 200000;
        wait_states   = 0;
        trace_enabled = 1'b0;
        trace_fd      = 0;

        if (!$value$plusargs("IMEM_HEX=%s", imem_hex_path)) begin
            $display("[ERROR] +IMEM_HEX=<path> plusarg is required");
            $fatal(1);
        end
        $readmemh(imem_hex_path, imem);

        if ($value$plusargs("DMEM_HEX=%s", dmem_hex_path)) begin
            $readmemh(dmem_hex_path, dmem);
        end

        if ($value$plusargs("TOHOST_ADDR=%s", tohost_arg_str)) begin
            if ($sscanf(tohost_arg_str, "0x%h", tohost_addr) != 1) begin
                if ($sscanf(tohost_arg_str, "0X%h", tohost_addr) != 1) begin
                    if ($sscanf(tohost_arg_str, "%h", tohost_addr) != 1) begin
                        $display("[ERROR] Invalid +TOHOST_ADDR=%0s", tohost_arg_str);
                        $fatal(1);
                    end
                end
            end
        end

        if (!$value$plusargs("MAX_CYCLES=%d", max_cycles)) begin
            max_cycles = 200000;
        end
        if (!$value$plusargs("WAIT_STATES=%d", wait_states)) begin
            wait_states = 0;
        end
        if (wait_states < 0) begin
            wait_states = 0;
        end

        if ($value$plusargs("TRACE_OUT=%s", trace_out_path)) begin
            trace_fd = $fopen(trace_out_path, "w");
            if (trace_fd == 0) begin
                $display("[ERROR] Failed to open +TRACE_OUT=%0s", trace_out_path);
                $fatal(1);
            end
            trace_enabled = 1'b1;
        end

        $display("[TB] IMEM_HEX=%0s", imem_hex_path);
        $display("[TB] TOHOST_ADDR=0x%08x MAX_CYCLES=%0d WAIT_STATES=%0d",
                 tohost_addr, max_cycles, wait_states);

        // Hold reset for a few cycles so imem_inst preloads PC=0 cleanly
        repeat (4) @(posedge clk);
        @(negedge clk);
        rst_n = 1'b1;
    end

    // -------------------------------------------------------------------------
    // 1-Cycle Synchronous I-MEM Fetch (Port 1)
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if ((imem_addr >= IMEM_BASE) && (imem_addr < (IMEM_BASE + IMEM_BYTES))) begin
            imem_inst <= imem[imem_addr[15:2]];
        end else begin
            imem_inst <= 32'h00000013;
        end
    end

    // -------------------------------------------------------------------------
    // Wishbone Slaves 0 (I-MEM RO) and 1 (D-MEM RW) with optional WAIT_STATES
    // -------------------------------------------------------------------------
    reg [31:0] next_tohost_word;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s0_ack          <= 1'b0;
            s0_dat_r        <= 32'd0;
            s0_busy         <= 1'b0;
            s0_wait_cnt     <= 0;
            s1_ack          <= 1'b0;
            s1_dat_r        <= 32'd0;
            s1_busy         <= 1'b0;
            s1_wait_cnt     <= 0;
            tohost_seen     <= 1'b0;
            tohost_val      <= 32'd0;
        end else begin
            // Slave 0: 64KB I-MEM read-only Wishbone slave
            if (s0_ack) begin
                s0_ack <= 1'b0;
            end else if (s0_cyc && s0_stb) begin
                if (!s0_busy) begin
                    if (wait_states == 0) begin
                        s0_dat_r <= s0_we ? 32'd0 : imem[s0_adr[15:2]];
                        s0_ack   <= 1'b1;
                    end else begin
                        s0_busy     <= 1'b1;
                        s0_wait_cnt <= wait_states - 1;
                    end
                end else if (s0_wait_cnt == 0) begin
                    s0_dat_r <= s0_we ? 32'd0 : imem[s0_adr[15:2]];
                    s0_ack   <= 1'b1;
                    s0_busy  <= 1'b0;
                end else begin
                    s0_wait_cnt <= s0_wait_cnt - 1;
                end
            end else begin
                s0_busy <= 1'b0;
            end

            // Slave 1: 64KB D-MEM RW Wishbone slave + tohost write detection
            if (s1_ack) begin
                s1_ack <= 1'b0;
            end else if (s1_cyc && s1_stb) begin
                if (!s1_busy) begin
                    if (wait_states == 0) begin
                        if (s1_we) begin
                            next_tohost_word = dmem[s1_adr[15:2]];
                            if (s1_sel[0]) next_tohost_word[ 7: 0] = s1_dat_w[ 7: 0];
                            if (s1_sel[1]) next_tohost_word[15: 8] = s1_dat_w[15: 8];
                            if (s1_sel[2]) next_tohost_word[23:16] = s1_dat_w[23:16];
                            if (s1_sel[3]) next_tohost_word[31:24] = s1_dat_w[31:24];
                            dmem[s1_adr[15:2]] <= next_tohost_word;

                            if (({s1_adr[31:2], 2'b00} == {tohost_addr[31:2], 2'b00}) &&
                                (next_tohost_word != 32'd0)) begin
                                tohost_seen <= 1'b1;
                                tohost_val  <= next_tohost_word;
                            end
                        end else begin
                            s1_dat_r <= dmem[s1_adr[15:2]];
                        end
                        s1_ack <= 1'b1;
                    end else begin
                        s1_busy     <= 1'b1;
                        s1_wait_cnt <= wait_states - 1;
                    end
                end else if (s1_wait_cnt == 0) begin
                    if (s1_we) begin
                        next_tohost_word = dmem[s1_adr[15:2]];
                        if (s1_sel[0]) next_tohost_word[ 7: 0] = s1_dat_w[ 7: 0];
                        if (s1_sel[1]) next_tohost_word[15: 8] = s1_dat_w[15: 8];
                        if (s1_sel[2]) next_tohost_word[23:16] = s1_dat_w[23:16];
                        if (s1_sel[3]) next_tohost_word[31:24] = s1_dat_w[31:24];
                        dmem[s1_adr[15:2]] <= next_tohost_word;

                        if (({s1_adr[31:2], 2'b00} == {tohost_addr[31:2], 2'b00}) &&
                            (next_tohost_word != 32'd0)) begin
                            tohost_seen <= 1'b1;
                            tohost_val  <= next_tohost_word;
                        end
                    end else begin
                        s1_dat_r <= dmem[s1_adr[15:2]];
                    end
                    s1_ack  <= 1'b1;
                    s1_busy <= 1'b0;
                end else begin
                    s1_wait_cnt <= s1_wait_cnt - 1;
                end
            end else begin
                s1_busy <= 1'b0;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Trace Logging, F5 Latency Monitor & Clean Termination
    // -------------------------------------------------------------------------
    task finish_report;
        input integer pass_flag;
        real avg_c, avg_r;
        begin
            if (trace_enabled && trace_fd != 0) begin
                $fclose(trace_fd);
                trace_fd = 0;
            end

            u_cov.report_coverage();

            if (f5_irq_count > 0) begin
                avg_c = $itor(f5_sum_commit_lat) / $itor(f5_irq_count);
                avg_r = $itor(f5_sum_retire_lat) / $itor(f5_irq_count);
                $display("F5_SUMMARY count=%0d commit_min=%0d commit_max=%0d commit_avg=%0.2f retire_min=%0d retire_max=%0d retire_avg=%0.2f",
                         f5_irq_count, f5_min_commit_lat, f5_max_commit_lat, avg_c,
                         f5_min_retire_lat, f5_max_retire_lat, avg_r);
            end

            if (pass_flag) begin
                $display("[PASS] tohost=0x%08x cycles=%0d retired=%0d",
                         tohost_val, cycle, u_cov.retired_insts);
                $finish;
            end else begin
                $display("[FAIL] tohost=0x%08x cycles=%0d retired=%0d",
                         tohost_val, cycle, u_cov.retired_insts);
                $fatal(1);
            end
        end
    endtask

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cycle              <= 0;
            tohost_wait_cnt    <= 0;
            prev_timer_pending <= 1'b0;
            irq_armed          <= 1'b0;
            irq_pend_cycle     <= 0;
            waiting_isr_retire <= 1'b0;
            isr_target_pc      <= 32'd0;
            isr_pend_cycle     <= 0;
            isr_commit_cycle   <= 0;
            f5_irq_count       <= 0;
            f5_min_commit_lat  <= 999999;
            f5_max_commit_lat  <= 0;
            f5_sum_commit_lat  <= 0;
            f5_min_retire_lat  <= 999999;
            f5_max_retire_lat  <= 0;
            f5_sum_retire_lat  <= 0;
        end else begin
            cycle <= cycle + 1;

            // Log architectural retirement first (matches IRQ-after-retire ordering)
            if (retire_valid && trace_enabled) begin
                $fwrite(trace_fd, "RETIRE %0d 0x%08x 0x%08x %0d x%0d 0x%08x\n",
                        cycle, retire_pc, retire_inst,
                        retire_reg_write, retire_rd, retire_wdata);
            end

            // Log committed trap (exception or timer interrupt)
            if (u_core.commit_trap_valid && trace_enabled) begin
                $fwrite(trace_fd, "TRAP %0d %0d 0x%08x 0x%08x\n",
                        cycle, u_core.commit_trap_is_interrupt,
                        {u_core.commit_trap_is_interrupt, u_core.commit_trap_cause},
                        u_core.commit_trap_pc);
            end

            // F5 timer interrupt latency tracking
            prev_timer_pending <= u_core.timer_interrupt_pending;
            if (u_core.timer_interrupt_pending) begin
                if (!prev_timer_pending && !irq_armed) begin
                    irq_armed      <= 1'b1;
                    irq_pend_cycle <= cycle;
                end
            end else if (!(u_core.commit_trap_valid && u_core.commit_trap_is_interrupt)) begin
                irq_armed <= 1'b0;
            end

            if (u_core.commit_trap_valid && u_core.commit_trap_is_interrupt) begin : f5_commit_blk
                integer c_lat;
                c_lat = irq_armed ? (cycle - irq_pend_cycle) : 0;
                if (c_lat < f5_min_commit_lat) f5_min_commit_lat <= c_lat;
                if (c_lat > f5_max_commit_lat) f5_max_commit_lat <= c_lat;
                f5_sum_commit_lat  <= f5_sum_commit_lat + c_lat;
                irq_armed          <= 1'b0;
                waiting_isr_retire <= 1'b1;
                isr_target_pc      <= u_core.mtvec_out;
                isr_pend_cycle     <= irq_armed ? irq_pend_cycle : cycle;
                isr_commit_cycle   <= cycle;
            end

            if (waiting_isr_retire && retire_valid && (retire_pc == isr_target_pc)) begin : f5_ret_blk
                integer c_lat, r_lat;
                c_lat = isr_commit_cycle - isr_pend_cycle;
                r_lat = cycle - isr_pend_cycle;
                f5_irq_count <= f5_irq_count + 1;
                if (r_lat < f5_min_retire_lat) f5_min_retire_lat <= r_lat;
                if (r_lat > f5_max_retire_lat) f5_max_retire_lat <= r_lat;
                f5_sum_retire_lat  <= f5_sum_retire_lat + r_lat;
                waiting_isr_retire <= 1'b0;
                $display("F5_IRQ event=%0d pend_cyc=%0d commit_cyc=%0d retire_cyc=%0d to_commit=%0d to_isr_retire=%0d",
                         f5_irq_count + 1, isr_pend_cycle, isr_commit_cycle, cycle, c_lat, r_lat);
            end

            // Termination check after retiring the tohost store
            if (tohost_seen) begin
                tohost_wait_cnt <= tohost_wait_cnt + 1;
                if (retire_valid || (tohost_wait_cnt >= 8)) begin
                    finish_report(tohost_val == 32'd1);
                end
            end else if (cycle >= max_cycles) begin
                if (trace_enabled && trace_fd != 0) begin
                    $fclose(trace_fd);
                    trace_fd = 0;
                end
                u_cov.report_coverage();
                $display("[FAIL] TIMEOUT after %0d cycles (tohost never written)", cycle);
                $fatal(1);
            end
        end
    end

endmodule
