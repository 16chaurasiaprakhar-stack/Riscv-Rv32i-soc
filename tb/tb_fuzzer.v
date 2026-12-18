`timescale 1ns / 1ps
`include "rv32i_defs.vh"

module tb_fuzzer;

    localparam IMEM_WORDS = 512;  // 2KB: 0x0000..0x03FC main, 0x0400..0x041C ISR
    localparam DMEM_WORDS = 256;  // 1KB: 0x0001_0000..0x0001_03FF
    localparam NUM_ROUNDS = 12;
    localparam HALT_IDX   = 250;
    localparam HALT_PC    = 32'h0000_03E8; // HALT_IDX * 4
    localparam ISR_IDX    = 256;           // 0x0000_0400
    localparam MAX_CYCLES_PER_ROUND = 4000;

    reg clk;
    reg rst_n;

    // 1-cycle synchronous instruction memory (matches sram_openram_1kb Port 1)
    reg  [31:0] imem [0:IMEM_WORDS-1];
    wire [31:0] imem_addr;
    reg  [31:0] imem_inst;

    // Core data memory interface & Wishbone interconnect signals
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

    // Slave 0 (I-SRAM mirror, read-only on data bus)
    wire [31:0] s0_adr, s0_dat_w;
    wire [3:0]  s0_sel;
    wire        s0_we, s0_stb, s0_cyc;
    reg  [31:0] s0_dat_r;
    reg         s0_ack;
    reg         s0_busy;
    reg  [1:0]  s0_wait_cnt;

    // Slave 1 (D-SRAM 1KB with LFSR-randomized 1..4 cycle ACK latency)
    reg  [31:0] dmem [0:DMEM_WORDS-1];
    wire [31:0] s1_adr, s1_dat_w;
    wire [3:0]  s1_sel;
    wire        s1_we, s1_stb, s1_cyc;
    reg  [31:0] s1_dat_r;
    reg         s1_ack;
    reg         s1_busy;
    reg  [1:0]  s1_wait_cnt;

    // Slave 2 (CLINT behavioral stub, returns 0)
    wire [31:0] s2_adr, s2_dat_w;
    wire [3:0]  s2_sel;
    wire        s2_we, s2_stb, s2_cyc;
    reg  [31:0] s2_dat_r;
    reg         s2_ack;
    reg         s2_busy;
    reg  [1:0]  s2_wait_cnt;

    // Retirement probe
    wire        retire_valid;
    wire        retire_reg_write;
    wire [31:0] retire_pc;
    wire [31:0] retire_inst;
    wire [4:0]  retire_rd;
    wire [31:0] retire_wdata;

    // PRNGs & seeds
    reg  [31:0] init_prog_seed;
    reg  [31:0] init_wb_seed;
    reg  [31:0] wb_lfsr;
    reg  [31:0] prog_lfsr;

    // Statistics & control
    integer total_cycles;
    integer total_retired;
    integer total_wb_txns;
    integer total_wb_stall_cycles;
    integer total_traps;
    integer total_misaligned_traps;
    integer total_access_fault_traps;
    integer total_ecall_traps;
    integer total_illegal_traps;
    integer total_inst_misalign_traps;
    integer total_mrets;
    integer total_branches_retired;
    integer total_loads_retired;
    integer total_stores_retired;
    integer total_csr_retired;
    integer errors;
    integer round_idx;
    integer round_cycles;
    reg     round_done;

    // Wishbone protocol monitor state
    reg        prev_wb_req;
    reg        prev_wb_ack;
    reg [31:0] hold_addr;
    reg [31:0] hold_wdata;
    reg [3:0]  hold_sel;
    reg        hold_we;
    reg        hold_re;

    // Golden RV32I + M-mode CSR architectural state
    reg [31:0] g_pc;
    reg [31:0] g_x [0:31];
    reg [31:0] g_dmem [0:DMEM_WORDS-1];
    reg        g_mstatus_mie;
    reg        g_mstatus_mpie;
    reg        g_mie_mtie;
    reg [29:0] g_mtvec_base;
    reg [29:0] g_mepc_base;
    reg [31:0] g_mcause;

    // Program generator tracking
    reg is_branch_target [0:IMEM_WORDS-1];

    // =========================================================================
    // DUT & Wishbone Interconnect
    // =========================================================================

    rv32i_core u_core (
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
        .timer_irq_i(1'b0),
        .ext_irq_i(1'b0),
        .retire_valid_o(retire_valid),
        .retire_reg_write_o(retire_reg_write),
        .retire_pc_o(retire_pc),
        .retire_inst_o(retire_inst),
        .retire_rd_o(retire_rd),
        .retire_wdata_o(retire_wdata)
    );

    wb_intercon u_intercon (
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

    always #5 clk = ~clk;

    // 1-cycle synchronous instruction memory fetch
    always @(posedge clk) begin
        if (imem_addr[31:2] < IMEM_WORDS) begin
            imem_inst <= imem[imem_addr[10:2]];
        end else begin
            imem_inst <= 32'h00000013;
        end
    end

    // =========================================================================
    // LFSR & Instruction Encoding Helpers
    // =========================================================================

    function [31:0] next_lfsr32;
        input [31:0] s;
        begin
            next_lfsr32 = {s[30:0], s[31] ^ s[21] ^ s[1] ^ s[0]};
            if (next_lfsr32 == 32'd0) begin
                next_lfsr32 = 32'hACE1_1357;
            end
        end
    endfunction

    function [31:0] enc_r;
        input [6:0] funct7;
        input [4:0] rs2;
        input [4:0] rs1;
        input [2:0] funct3;
        input [4:0] rd;
        begin
            enc_r = {funct7, rs2, rs1, funct3, rd, `OPCODE_OP};
        end
    endfunction

    function [31:0] enc_i;
        input [11:0] imm12;
        input [4:0]  rs1;
        input [2:0]  funct3;
        input [4:0]  rd;
        input [6:0]  opcode;
        begin
            enc_i = {imm12, rs1, funct3, rd, opcode};
        end
    endfunction

    function [31:0] enc_s;
        input [11:0] imm12;
        input [4:0]  rs2;
        input [4:0]  rs1;
        input [2:0]  funct3;
        begin
            enc_s = {imm12[11:5], rs2, rs1, funct3, imm12[4:0], `OPCODE_STORE};
        end
    endfunction

    function [31:0] enc_b;
        input [12:0] imm13;
        input [4:0]  rs2;
        input [4:0]  rs1;
        input [2:0]  funct3;
        begin
            enc_b = {imm13[12], imm13[10:5], rs2, rs1, funct3, imm13[4:1], imm13[11], `OPCODE_BRANCH};
        end
    endfunction

    function [31:0] enc_u;
        input [19:0] imm20;
        input [4:0]  rd;
        input [6:0]  opcode;
        begin
            enc_u = {imm20, rd, opcode};
        end
    endfunction

    function [31:0] enc_j;
        input [20:0] imm21;
        input [4:0]  rd;
        begin
            enc_j = {imm21[20], imm21[10:1], imm21[11], imm21[19:12], rd, `OPCODE_JAL};
        end
    endfunction

    function [31:0] enc_csr;
        input [11:0] csr_addr;
        input [4:0]  rs1_uimm;
        input [2:0]  funct3;
        input [4:0]  rd;
        begin
            enc_csr = {csr_addr, rs1_uimm, funct3, rd, `OPCODE_SYSTEM};
        end
    endfunction

    task advance_prog_lfsr;
        begin
            prog_lfsr = next_lfsr32(prog_lfsr);
        end
    endtask

    function [4:0] pick_gpr_rd;
        input [31:0] r;
        begin
            if (r[4:0] == 5'd0) begin
                pick_gpr_rd = (r[7:5] == 3'd0) ? 5'd0 : ({2'b00, r[7:5]}); // ~5% x0
            end else if (r[4:0] >= 5'd28) begin
                pick_gpr_rd = {2'b00, r[7:5]} + 5'd1; // keep x28..x31 reserved
            end else begin
                pick_gpr_rd = r[4:0];
            end
        end
    endfunction

    function [4:0] pick_gpr_nz;
        input [31:0] r;
        begin
            pick_gpr_nz = (r[4:0] % 27) + 5'd1; // x1..x27
        end
    endfunction

    function [4:0] pick_gpr_src;
        input [31:0] r;
        begin
            if (r[4:0] == 5'd0) begin
                pick_gpr_src = 5'd0;
            end else begin
                pick_gpr_src = (r[4:0] % 27) + 5'd1;
            end
        end
    endfunction

    // =========================================================================
    // Wishbone Slaves with LFSR-Randomized 1..4 Cycle ACK Latency
    // =========================================================================

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wb_lfsr     <= init_wb_seed;
            s0_ack      <= 1'b0;
            s0_dat_r    <= 32'd0;
            s0_busy     <= 1'b0;
            s0_wait_cnt <= 2'd0;
            s1_ack      <= 1'b0;
            s1_dat_r    <= 32'd0;
            s1_busy     <= 1'b0;
            s1_wait_cnt <= 2'd0;
            s2_ack      <= 1'b0;
            s2_dat_r    <= 32'd0;
            s2_busy     <= 1'b0;
            s2_wait_cnt <= 2'd0;
        end else begin
            wb_lfsr <= next_lfsr32(wb_lfsr);

            // Slave 0: read-only I-SRAM mirror (0x0000_0000 - 0x0000_03FF)
            if (s0_ack) begin
                s0_ack <= 1'b0;
            end else if (s0_cyc && s0_stb) begin
                if (!s0_busy) begin
                    if (wb_lfsr[1:0] == 2'd0) begin
                        s0_dat_r <= s0_we ? 32'd0 : imem[s0_adr[9:2]];
                        s0_ack   <= 1'b1;
                    end else begin
                        s0_busy     <= 1'b1;
                        s0_wait_cnt <= wb_lfsr[1:0] - 2'd1;
                    end
                end else if (s0_wait_cnt == 2'd0) begin
                    s0_dat_r <= s0_we ? 32'd0 : imem[s0_adr[9:2]];
                    s0_ack   <= 1'b1;
                    s0_busy  <= 1'b0;
                end else begin
                    s0_wait_cnt <= s0_wait_cnt - 2'd1;
                end
            end else begin
                s0_busy     <= 1'b0;
                s0_wait_cnt <= 2'd0;
            end

            // Slave 1: 1KB D-SRAM (0x0001_0000 - 0x0001_03FF)
            if (s1_ack) begin
                s1_ack <= 1'b0;
            end else if (s1_cyc && s1_stb) begin
                if (!s1_busy) begin
                    if (wb_lfsr[3:2] == 2'd0) begin
                        if (s1_we) begin
                            if (s1_sel[0]) dmem[s1_adr[9:2]][ 7: 0] <= s1_dat_w[ 7: 0];
                            if (s1_sel[1]) dmem[s1_adr[9:2]][15: 8] <= s1_dat_w[15: 8];
                            if (s1_sel[2]) dmem[s1_adr[9:2]][23:16] <= s1_dat_w[23:16];
                            if (s1_sel[3]) dmem[s1_adr[9:2]][31:24] <= s1_dat_w[31:24];
                        end else begin
                            s1_dat_r <= dmem[s1_adr[9:2]];
                        end
                        s1_ack <= 1'b1;
                    end else begin
                        s1_busy     <= 1'b1;
                        s1_wait_cnt <= wb_lfsr[3:2] - 2'd1;
                    end
                end else if (s1_wait_cnt == 2'd0) begin
                    if (s1_we) begin
                        if (s1_sel[0]) dmem[s1_adr[9:2]][ 7: 0] <= s1_dat_w[ 7: 0];
                        if (s1_sel[1]) dmem[s1_adr[9:2]][15: 8] <= s1_dat_w[15: 8];
                        if (s1_sel[2]) dmem[s1_adr[9:2]][23:16] <= s1_dat_w[23:16];
                        if (s1_sel[3]) dmem[s1_adr[9:2]][31:24] <= s1_dat_w[31:24];
                    end else begin
                        s1_dat_r <= dmem[s1_adr[9:2]];
                    end
                    s1_ack  <= 1'b1;
                    s1_busy <= 1'b0;
                end else begin
                    s1_wait_cnt <= s1_wait_cnt - 2'd1;
                end
            end else begin
                s1_busy     <= 1'b0;
                s1_wait_cnt <= 2'd0;
            end

            // Slave 2: CLINT stub (0xF000_0000 - 0xF000_000F)
            if (s2_ack) begin
                s2_ack <= 1'b0;
            end else if (s2_cyc && s2_stb) begin
                if (!s2_busy) begin
                    if (wb_lfsr[5:4] == 2'd0) begin
                        s2_dat_r <= 32'd0;
                        s2_ack   <= 1'b1;
                    end else begin
                        s2_busy     <= 1'b1;
                        s2_wait_cnt <= wb_lfsr[5:4] - 2'd1;
                    end
                end else if (s2_wait_cnt == 2'd0) begin
                    s2_dat_r <= 32'd0;
                    s2_ack   <= 1'b1;
                    s2_busy  <= 1'b0;
                end else begin
                    s2_wait_cnt <= s2_wait_cnt - 2'd1;
                end
            end else begin
                s2_busy     <= 1'b0;
                s2_wait_cnt <= 2'd0;
            end
        end
    end

    // =========================================================================
    // Wishbone Protocol & Pipeline Stall Monitor
    // =========================================================================

    always @(posedge clk) begin
        if (rst_n) begin
            if (wb_m_cyc !== wb_m_stb) begin
                $display("[FAIL][WB] Cycle %0d | wb_m_cyc (%b) != wb_m_stb (%b)",
                         total_cycles, wb_m_cyc, wb_m_stb);
                errors = errors + 1;
                $fatal(1);
            end

            if (dmem_ack && dmem_err) begin
                $display("[FAIL][WB] Cycle %0d | Simultaneous dmem_ack and dmem_err", total_cycles);
                errors = errors + 1;
                $fatal(1);
            end

            if (dmem_ack && !(wb_m_cyc && wb_m_stb)) begin
                $display("[FAIL][WB] Cycle %0d | Spurious dmem_ack without active request", total_cycles);
                errors = errors + 1;
                $fatal(1);
            end

            if (dmem_ack && prev_wb_ack) begin
                $display("[FAIL][WB] Cycle %0d | Consecutive dmem_ack pulses", total_cycles);
                errors = errors + 1;
                $fatal(1);
            end

            if (dmem_ack && retire_valid) begin
                $display("[FAIL][WB] Cycle %0d | retire_valid asserted during dmem_ack cycle (pc=0x%08h)",
                         total_cycles, retire_pc);
                errors = errors + 1;
                $fatal(1);
            end

            if (wb_m_cyc && wb_m_stb && !dmem_ack && !dmem_err) begin
                total_wb_stall_cycles = total_wb_stall_cycles + 1;
                if (!prev_wb_req || prev_wb_ack) begin
                    total_wb_txns = total_wb_txns + 1;
                    hold_addr     = dmem_addr;
                    hold_wdata    = dmem_wdata;
                    hold_sel      = dmem_sel;
                    hold_we       = dmem_we;
                    hold_re       = dmem_re;
                end else begin
                    if (dmem_addr  !== hold_addr  || dmem_wdata !== hold_wdata ||
                        dmem_sel   !== hold_sel   || dmem_we    !== hold_we    ||
                        dmem_re    !== hold_re) begin
                        $display("[FAIL][WB] Cycle %0d | Wishbone signals mutated mid-stall!", total_cycles);
                        errors = errors + 1;
                        $fatal(1);
                    end
                end
            end

            prev_wb_req <= wb_m_cyc && wb_m_stb;
            prev_wb_ack <= dmem_ack;
        end else begin
            prev_wb_req <= 1'b0;
            prev_wb_ack <= 1'b0;
        end
    end

    // =========================================================================
    // Golden RV32I + M-Mode CSR Architectural Reference Model
    // =========================================================================

    task golden_reset;
        integer k;
        begin
            g_pc           = 32'd0;
            g_mstatus_mie  = 1'b0;
            g_mstatus_mpie = 1'b0;
            g_mie_mtie     = 1'b0;
            g_mtvec_base   = 30'd0;
            g_mepc_base    = 30'd0;
            g_mcause       = 32'd0;
            for (k = 0; k < 32; k = k + 1) begin
                g_x[k] = 32'd0;
            end
        end
    endtask

    function [31:0] golden_read_csr;
        input [11:0] addr;
        begin
            case (addr)
                `CSR_MSTATUS: golden_read_csr = {19'd0, 2'b11, 3'd0, g_mstatus_mpie, 3'd0, g_mstatus_mie, 3'd0};
                `CSR_MIE:     golden_read_csr = {24'd0, g_mie_mtie, 7'd0};
                `CSR_MTVEC:   golden_read_csr = {g_mtvec_base, 2'b00};
                `CSR_MEPC:    golden_read_csr = {g_mepc_base, 2'b00};
                `CSR_MCAUSE:  golden_read_csr = g_mcause;
                `CSR_MIP:     golden_read_csr = 32'd0;
                default:      golden_read_csr = 32'd0;
            endcase
        end
    endfunction

    task golden_write_csr;
        input [11:0] addr;
        input [31:0] val;
        begin
            case (addr)
                `CSR_MSTATUS: begin
                    g_mstatus_mie  = val[3];
                    g_mstatus_mpie = val[7];
                end
                `CSR_MIE:    g_mie_mtie   = val[7];
                `CSR_MTVEC:  g_mtvec_base = val[31:2];
                `CSR_MEPC:   g_mepc_base  = val[31:2];
                `CSR_MCAUSE: g_mcause     = val;
                default:     ;
            endcase
        end
    endtask

    task golden_take_trap;
        input [30:0] cause;
        input [31:0] epc;
        begin
            g_mstatus_mpie = g_mstatus_mie;
            g_mstatus_mie  = 1'b0;
            g_mepc_base    = epc[31:2];
            g_mcause       = {1'b0, cause};
            g_pc           = {g_mtvec_base, 2'b00};

            total_traps = total_traps + 1;
            case (cause)
                `TRAP_INST_ADDR_MISALIGNED: total_inst_misalign_traps = total_inst_misalign_traps + 1;
                `TRAP_ILLEGAL_INST:         total_illegal_traps       = total_illegal_traps + 1;
                `TRAP_LOAD_ADDR_MISALIGNED,
                `TRAP_STORE_ADDR_MISALIGNED: total_misaligned_traps   = total_misaligned_traps + 1;
                `TRAP_LOAD_ACCESS_FAULT,
                `TRAP_STORE_ACCESS_FAULT:   total_access_fault_traps  = total_access_fault_traps + 1;
                `TRAP_ECALL_MMODE:          total_ecall_traps         = total_ecall_traps + 1;
                default:                    ;
            endcase
        end
    endtask

    task golden_step_instruction;
        output        did_trap;
        output        exp_reg_write;
        output [4:0]  exp_rd;
        output [31:0] exp_wdata;
        output [31:0] step_pc;
        output [31:0] step_inst;

        reg [6:0]  opc;
        reg [2:0]  f3;
        reg [6:0]  f7;
        reg [11:0] f12;
        reg [4:0]  rs1, rs2, rd;
        reg [31:0] v1, v2, imm, target, addr, raw_word, res;
        reg        taken, misalign, csr_we, valid_csr;
        reg [31:0] old_csr, new_csr, op_val;
        begin
            step_pc   = g_pc;
            step_inst = (g_pc[31:2] < IMEM_WORDS) ? imem[g_pc[10:2]] : 32'h00000013;
            did_trap      = 1'b0;
            exp_reg_write = 1'b0;
            exp_rd        = 5'd0;
            exp_wdata     = 32'd0;

            opc = step_inst[6:0];
            rd  = step_inst[11:7];
            f3  = step_inst[14:12];
            rs1 = step_inst[19:15];
            rs2 = step_inst[24:20];
            f7  = step_inst[31:25];
            f12 = step_inst[31:20];
            v1  = (rs1 == 5'd0) ? 32'd0 : g_x[rs1];
            v2  = (rs2 == 5'd0) ? 32'd0 : g_x[rs2];

            case (opc)
                `OPCODE_LUI: begin
                    res = {step_inst[31:12], 12'b0};
                    exp_reg_write = (rd != 5'd0);
                    exp_rd        = rd;
                    exp_wdata     = (rd != 5'd0) ? res : 32'd0;
                    if (rd != 5'd0) g_x[rd] = res;
                    g_pc = g_pc + 32'd4;
                end

                `OPCODE_AUIPC: begin
                    res = g_pc + {step_inst[31:12], 12'b0};
                    exp_reg_write = (rd != 5'd0);
                    exp_rd        = rd;
                    exp_wdata     = (rd != 5'd0) ? res : 32'd0;
                    if (rd != 5'd0) g_x[rd] = res;
                    g_pc = g_pc + 32'd4;
                end

                `OPCODE_JAL: begin
                    imm    = {{12{step_inst[31]}}, step_inst[19:12], step_inst[20], step_inst[30:21], 1'b0};
                    target = g_pc + imm;
                    if (target[1:0] != 2'b00) begin
                        did_trap = 1'b1;
                        golden_take_trap(`TRAP_INST_ADDR_MISALIGNED, g_pc);
                    end else begin
                        res = g_pc + 32'd4;
                        exp_reg_write = (rd != 5'd0);
                        exp_rd        = rd;
                        exp_wdata     = (rd != 5'd0) ? res : 32'd0;
                        if (rd != 5'd0) g_x[rd] = res;
                        g_pc = target;
                    end
                end

                `OPCODE_JALR: begin
                    imm    = {{20{step_inst[31]}}, step_inst[31:20]};
                    target = (v1 + imm) & ~32'd1;
                    if (target[1:0] != 2'b00) begin
                        did_trap = 1'b1;
                        golden_take_trap(`TRAP_INST_ADDR_MISALIGNED, g_pc);
                    end else begin
                        res = g_pc + 32'd4;
                        exp_reg_write = (rd != 5'd0);
                        exp_rd        = rd;
                        exp_wdata     = (rd != 5'd0) ? res : 32'd0;
                        if (rd != 5'd0) g_x[rd] = res;
                        g_pc = target;
                    end
                end

                `OPCODE_BRANCH: begin
                    imm    = {{20{step_inst[31]}}, step_inst[7], step_inst[30:25], step_inst[11:8], 1'b0};
                    target = g_pc + imm;
                    case (f3)
                        `BR_BEQ:  taken = (v1 == v2);
                        `BR_BNE:  taken = (v1 != v2);
                        `BR_BLT:  taken = ($signed(v1) < $signed(v2));
                        `BR_BGE:  taken = ($signed(v1) >= $signed(v2));
                        `BR_BLTU: taken = (v1 < v2);
                        `BR_BGEU: taken = (v1 >= v2);
                        default:  taken = 1'b0;
                    endcase
                    if (taken && (target[1:0] != 2'b00)) begin
                        did_trap = 1'b1;
                        golden_take_trap(`TRAP_INST_ADDR_MISALIGNED, g_pc);
                    end else begin
                        total_branches_retired = total_branches_retired + 1;
                        g_pc = taken ? target : (g_pc + 32'd4);
                    end
                end

                `OPCODE_LOAD: begin
                    imm      = {{20{step_inst[31]}}, step_inst[31:20]};
                    addr     = v1 + imm;
                    misalign = ((f3[1:0] == 2'b10) && (addr[1:0] != 2'b00)) ||
                               ((f3[1:0] == 2'b01) && (addr[0]   != 1'b0));
                    if (misalign) begin
                        did_trap = 1'b1;
                        golden_take_trap(`TRAP_LOAD_ADDR_MISALIGNED, g_pc);
                    end else if (!((addr[31:10] == 22'd0) ||
                                   (addr[31:10] == 22'h000040) ||
                                   (addr[31:4]  == 28'hF000000))) begin
                        did_trap = 1'b1;
                        golden_take_trap(`TRAP_LOAD_ACCESS_FAULT, g_pc);
                    end else begin
                        if (addr[31:10] == 22'd0) begin
                            raw_word = imem[addr[9:2]];
                        end else if (addr[31:10] == 22'h000040) begin
                            raw_word = g_dmem[addr[9:2]];
                        end else begin
                            raw_word = 32'd0;
                        end
                        case (f3)
                            3'b000: begin
                                case (addr[1:0])
                                    2'b00: res = {{24{raw_word[7]}},  raw_word[7:0]};
                                    2'b01: res = {{24{raw_word[15]}}, raw_word[15:8]};
                                    2'b10: res = {{24{raw_word[23]}}, raw_word[23:16]};
                                    2'b11: res = {{24{raw_word[31]}}, raw_word[31:24]};
                                endcase
                            end
                            3'b100: begin
                                case (addr[1:0])
                                    2'b00: res = {24'b0, raw_word[7:0]};
                                    2'b01: res = {24'b0, raw_word[15:8]};
                                    2'b10: res = {24'b0, raw_word[23:16]};
                                    2'b11: res = {24'b0, raw_word[31:24]};
                                endcase
                            end
                            3'b001: res = addr[1] ? {{16{raw_word[31]}}, raw_word[31:16]} : {{16{raw_word[15]}}, raw_word[15:0]};
                            3'b101: res = addr[1] ? {16'b0, raw_word[31:16]} : {16'b0, raw_word[15:0]};
                            3'b010: res = raw_word;
                            default: res = raw_word;
                        endcase
                        total_loads_retired = total_loads_retired + 1;
                        exp_reg_write = (rd != 5'd0);
                        exp_rd        = rd;
                        exp_wdata     = (rd != 5'd0) ? res : 32'd0;
                        if (rd != 5'd0) g_x[rd] = res;
                        g_pc = g_pc + 32'd4;
                    end
                end

                `OPCODE_STORE: begin
                    imm      = {{20{step_inst[31]}}, step_inst[31:25], step_inst[11:7]};
                    addr     = v1 + imm;
                    misalign = ((f3[1:0] == 2'b10) && (addr[1:0] != 2'b00)) ||
                               ((f3[1:0] == 2'b01) && (addr[0]   != 1'b0));
                    if (misalign) begin
                        did_trap = 1'b1;
                        golden_take_trap(`TRAP_STORE_ADDR_MISALIGNED, g_pc);
                    end else if (!((addr[31:10] == 22'd0) ||
                                   (addr[31:10] == 22'h000040) ||
                                   (addr[31:4]  == 28'hF000000))) begin
                        did_trap = 1'b1;
                        golden_take_trap(`TRAP_STORE_ACCESS_FAULT, g_pc);
                    end else begin
                        if (addr[31:10] == 22'h000040) begin
                            case (f3[1:0])
                                2'b00: begin
                                    case (addr[1:0])
                                        2'b00: g_dmem[addr[9:2]][ 7: 0] = v2[7:0];
                                        2'b01: g_dmem[addr[9:2]][15: 8] = v2[7:0];
                                        2'b10: g_dmem[addr[9:2]][23:16] = v2[7:0];
                                        2'b11: g_dmem[addr[9:2]][31:24] = v2[7:0];
                                    endcase
                                end
                                2'b01: begin
                                    if (addr[1]) g_dmem[addr[9:2]][31:16] = v2[15:0];
                                    else         g_dmem[addr[9:2]][15: 0] = v2[15:0];
                                end
                                2'b10: g_dmem[addr[9:2]] = v2;
                                default: ;
                            endcase
                        end
                        total_stores_retired = total_stores_retired + 1;
                        g_pc = g_pc + 32'd4;
                    end
                end

                `OPCODE_OP_IMM: begin
                    imm = {{20{step_inst[31]}}, step_inst[31:20]};
                    case (f3)
                        3'b000: res = v1 + imm;
                        3'b010: res = ($signed(v1) < $signed(imm)) ? 32'd1 : 32'd0;
                        3'b011: res = (v1 < imm) ? 32'd1 : 32'd0;
                        3'b100: res = v1 ^ imm;
                        3'b110: res = v1 | imm;
                        3'b111: res = v1 & imm;
                        3'b001: res = v1 << imm[4:0];
                        3'b101: begin
                            if (f7 == 7'b0100000) res = $signed(v1) >>> imm[4:0];
                            else                  res = v1 >> imm[4:0];
                        end
                        default: res = 32'd0;
                    endcase
                    exp_reg_write = (rd != 5'd0);
                    exp_rd        = rd;
                    exp_wdata     = (rd != 5'd0) ? res : 32'd0;
                    if (rd != 5'd0) g_x[rd] = res;
                    g_pc = g_pc + 32'd4;
                end

                `OPCODE_OP: begin
                    case (f3)
                        3'b000: res = (f7 == 7'b0100000) ? (v1 - v2) : (v1 + v2);
                        3'b001: res = v1 << v2[4:0];
                        3'b010: res = ($signed(v1) < $signed(v2)) ? 32'd1 : 32'd0;
                        3'b011: res = (v1 < v2) ? 32'd1 : 32'd0;
                        3'b100: res = v1 ^ v2;
                        3'b101: begin
                            if (f7 == 7'b0100000) res = $signed(v1) >>> v2[4:0];
                            else                  res = v1 >> v2[4:0];
                        end
                        3'b110: res = v1 | v2;
                        3'b111: res = v1 & v2;
                        default: res = 32'd0;
                    endcase
                    exp_reg_write = (rd != 5'd0);
                    exp_rd        = rd;
                    exp_wdata     = (rd != 5'd0) ? res : 32'd0;
                    if (rd != 5'd0) g_x[rd] = res;
                    g_pc = g_pc + 32'd4;
                end

                `OPCODE_MISC_MEM: begin
                    g_pc = g_pc + 32'd4;
                end

                `OPCODE_SYSTEM: begin
                    if (f3 == 3'b000) begin
                        case (f12)
                            12'h000: begin
                                did_trap = 1'b1;
                                golden_take_trap(`TRAP_ECALL_MMODE, g_pc);
                            end
                            12'h105: begin
                                g_pc = g_pc + 32'd4;
                            end
                            12'h302: begin
                                g_mstatus_mie  = g_mstatus_mpie;
                                g_mstatus_mpie = 1'b1;
                                g_pc           = {g_mepc_base, 2'b00};
                                total_mrets    = total_mrets + 1;
                            end
                            default: begin
                                did_trap = 1'b1;
                                golden_take_trap(`TRAP_ILLEGAL_INST, g_pc);
                            end
                        endcase
                    end else begin
                        valid_csr = (f12 == `CSR_MSTATUS) || (f12 == `CSR_MIE) ||
                                    (f12 == `CSR_MTVEC)   || (f12 == `CSR_MEPC) ||
                                    (f12 == `CSR_MCAUSE)  || (f12 == `CSR_MIP);
                        if (!valid_csr || (f3 == 3'b100)) begin
                            did_trap = 1'b1;
                            golden_take_trap(`TRAP_ILLEGAL_INST, g_pc);
                        end else begin
                            old_csr = golden_read_csr(f12);
                            op_val  = f3[2] ? {27'd0, rs1} : v1;
                            csr_we  = 1'b0;
                            new_csr = old_csr;
                            case (f3)
                                `CSR_OP_RW, `CSR_OP_RWI: begin
                                    csr_we  = 1'b1;
                                    new_csr = op_val;
                                end
                                `CSR_OP_RS, `CSR_OP_RSI: begin
                                    csr_we  = (op_val != 32'd0);
                                    new_csr = old_csr | op_val;
                                end
                                `CSR_OP_RC, `CSR_OP_RCI: begin
                                    csr_we  = (op_val != 32'd0);
                                    new_csr = old_csr & ~op_val;
                                end
                                default: ;
                            endcase
                            if (csr_we) golden_write_csr(f12, new_csr);
                            total_csr_retired = total_csr_retired + 1;
                            exp_reg_write     = (rd != 5'd0);
                            exp_rd            = rd;
                            exp_wdata         = (rd != 5'd0) ? old_csr : 32'd0;
                            if (rd != 5'd0) g_x[rd] = old_csr;
                            g_pc = g_pc + 32'd4;
                        end
                    end
                end

                default: begin
                    did_trap = 1'b1;
                    golden_take_trap(`TRAP_ILLEGAL_INST, g_pc);
                end
            endcase
        end
    endtask

    // =========================================================================
    // Scoreboard Evaluation on Every Retired Instruction
    // =========================================================================

    reg        step_trapped;
    reg        exp_we;
    reg [4:0]  exp_rd_val;
    reg [31:0] exp_wdata_val;
    reg [31:0] exp_pc;
    reg [31:0] exp_inst;
    integer    trap_guard;

    always @(posedge clk) begin
        if (rst_n && !round_done) begin
            round_cycles = round_cycles + 1;
            total_cycles = total_cycles + 1;

            if (retire_valid) begin
                // Advance golden model through any synchronous traps before next retired instruction
                step_trapped = 1'b1;
                trap_guard   = 0;
                while (step_trapped && trap_guard < 8) begin
                    golden_step_instruction(step_trapped, exp_we, exp_rd_val, exp_wdata_val, exp_pc, exp_inst);
                    trap_guard = trap_guard + 1;
                end

                if (step_trapped) begin
                    $display("[FAIL] Golden model trapped >8 times consecutively at PC 0x%08h", g_pc);
                    errors = errors + 1;
                    $fatal(1);
                end

                if (retire_pc        !== exp_pc        ||
                    retire_inst      !== exp_inst      ||
                    retire_reg_write !== exp_we        ||
                    retire_rd        !== exp_rd_val    ||
                    retire_wdata     !== exp_wdata_val) begin
                    $display("============================================================");
                    $display("[FAIL][FUZZER MISMATCH] Round %0d | TotalCycle %0d | Retired #%0d",
                             round_idx, total_cycles, total_retired + 1);
                    $display("  Expected: PC=0x%08h inst=0x%08h we=%0b rd=x%0d wdata=0x%08h",
                             exp_pc, exp_inst, exp_we, exp_rd_val, exp_wdata_val);
                    $display("  Actual:   PC=0x%08h inst=0x%08h we=%0b rd=x%0d wdata=0x%08h",
                             retire_pc, retire_inst, retire_reg_write, retire_rd, retire_wdata);
                    $display("============================================================");
                    errors = errors + 1;
                    $fatal(1);
                end

                total_retired = total_retired + 1;

                if (retire_pc == HALT_PC) begin
                    round_done = 1'b1;
                end
            end
        end
    end

    // =========================================================================
    // Randomized Hazard Instruction Stream Generator
    // =========================================================================

    task emit_random_alu;
        input integer idx;
        reg [4:0]  rd, rs1, rs2;
        reg [2:0]  f3;
        reg [6:0]  f7;
        reg [11:0] imm12;
        reg [19:0] imm20;
        reg [3:0]  sub;
        begin
            advance_prog_lfsr();
            rd  = pick_gpr_rd(prog_lfsr);
            advance_prog_lfsr();
            rs1 = pick_gpr_src(prog_lfsr);
            rs2 = pick_gpr_src(prog_lfsr >> 8);
            sub = prog_lfsr[19:16];

            if (sub < 4'd6) begin
                // R-type OP
                case (prog_lfsr[22:20])
                    3'd0: begin f3 = 3'b000; f7 = prog_lfsr[23] ? 7'b0100000 : 7'b0000000; end
                    3'd1: begin f3 = 3'b001; f7 = 7'b0000000; end
                    3'd2: begin f3 = 3'b010; f7 = 7'b0000000; end
                    3'd3: begin f3 = 3'b011; f7 = 7'b0000000; end
                    3'd4: begin f3 = 3'b100; f7 = 7'b0000000; end
                    3'd5: begin f3 = 3'b101; f7 = prog_lfsr[23] ? 7'b0100000 : 7'b0000000; end
                    3'd6: begin f3 = 3'b110; f7 = 7'b0000000; end
                    default: begin f3 = 3'b111; f7 = 7'b0000000; end
                endcase
                imem[idx] = enc_r(f7, rs2, rs1, f3, rd);
            end else if (sub < 4'd12) begin
                // I-type OP_IMM
                imm12 = prog_lfsr[31:20];
                case (prog_lfsr[15:13])
                    3'd0: f3 = 3'b000;
                    3'd1: begin f3 = 3'b001; imm12 = {7'b0000000, prog_lfsr[24:20]}; end
                    3'd2: f3 = 3'b010;
                    3'd3: f3 = 3'b011;
                    3'd4: f3 = 3'b100;
                    3'd5: begin f3 = 3'b101; imm12 = {prog_lfsr[25] ? 7'b0100000 : 7'b0000000, prog_lfsr[24:20]}; end
                    3'd6: f3 = 3'b110;
                    default: f3 = 3'b111;
                endcase
                imem[idx] = enc_i(imm12, rs1, f3, rd, `OPCODE_OP_IMM);
            end else if (sub < 4'd14) begin
                imm20 = prog_lfsr[31:12];
                imem[idx] = enc_u(imm20, rd, `OPCODE_LUI);
            end else begin
                imm20 = prog_lfsr[31:12];
                imem[idx] = enc_u(imm20, rd, `OPCODE_AUIPC);
            end
        end
    endtask

    task emit_random_mem;
        input integer idx;
        input        force_store;
        reg [4:0]  rd, rs2;
        reg [11:0] off;
        reg [2:0]  f3;
        reg        is_store;
        begin
            advance_prog_lfsr();
            is_store = force_store || prog_lfsr[0];
            rd       = pick_gpr_rd(prog_lfsr >> 4);
            rs2      = pick_gpr_src(prog_lfsr >> 12);
            off      = {2'b00, prog_lfsr[23:16], 2'b00}; // word-aligned 0..1020

            if (!is_store) begin
                case (prog_lfsr[26:24])
                    3'd0: begin f3 = 3'b000; off = {2'b00, prog_lfsr[23:14]}; end // LB
                    3'd1: begin f3 = 3'b100; off = {2'b00, prog_lfsr[23:14]}; end // LBU
                    3'd2: begin f3 = 3'b001; off = {2'b00, prog_lfsr[23:15], 1'b0}; end // LH
                    3'd3: begin f3 = 3'b101; off = {2'b00, prog_lfsr[23:15], 1'b0}; end // LHU
                    default: begin f3 = 3'b010; end // LW
                endcase
                imem[idx] = enc_i(off, 5'd29, f3, rd, `OPCODE_LOAD);
            end else begin
                case (prog_lfsr[25:24])
                    2'd0: begin f3 = 3'b000; off = {2'b00, prog_lfsr[23:14]}; end // SB
                    2'd1: begin f3 = 3'b001; off = {2'b00, prog_lfsr[23:15], 1'b0}; end // SH
                    default: begin f3 = 3'b010; end // SW
                endcase
                imem[idx] = enc_s(off, rs2, 5'd29, f3);
            end
        end
    endtask

    task emit_random_csr;
        input integer idx;
        reg [4:0]  rd, rs1_uimm;
        reg [2:0]  f3;
        reg [11:0] csr_a;
        reg        ro_only;
        begin
            advance_prog_lfsr();
            rd      = pick_gpr_rd(prog_lfsr);
            ro_only = (prog_lfsr[7:5] == 3'd0); // ~12.5% explicit Rule F2 read-only op
            case (prog_lfsr[10:8])
                3'd0: csr_a = `CSR_MSTATUS;
                3'd1: csr_a = `CSR_MIE;
                3'd2: csr_a = `CSR_MEPC;
                3'd3: csr_a = `CSR_MCAUSE;
                3'd4: begin csr_a = `CSR_MTVEC; ro_only = 1'b1; end // preserve mtvec = 0x400
                default: begin csr_a = `CSR_MIP; ro_only = 1'b1; end
            endcase

            if (ro_only) begin
                case (prog_lfsr[12:11])
                    2'd0: f3 = `CSR_OP_RS;
                    2'd1: f3 = `CSR_OP_RC;
                    2'd2: f3 = `CSR_OP_RSI;
                    default: f3 = `CSR_OP_RCI;
                endcase
                rs1_uimm = 5'd0;
            end else begin
                case (prog_lfsr[15:13])
                    3'd0: f3 = `CSR_OP_RW;
                    3'd1: f3 = `CSR_OP_RS;
                    3'd2: f3 = `CSR_OP_RC;
                    3'd3: f3 = `CSR_OP_RWI;
                    3'd4: f3 = `CSR_OP_RSI;
                    default: f3 = `CSR_OP_RCI;
                endcase
                rs1_uimm = (f3[2]) ? prog_lfsr[20:16] : pick_gpr_src(prog_lfsr >> 16);
            end
            imem[idx] = enc_csr(csr_a, rs1_uimm, f3, rd);
        end
    endtask

    task build_round_program;
        input integer r_idx;
        integer idx, k, span, tgt, max_fwd, loop_start, loop_end, loop_len;
        reg        range_has_target;
        reg [4:0]  rd, rs1, rs2, rt;
        reg [2:0]  f3;
        reg [11:0] off;
        reg [12:0] boff;
        reg [20:0] joff;
        reg [3:0]  cat;
        begin
            // Clear IMEM to NOP and preload DMEM identically in DUT & golden
            for (idx = 0; idx < IMEM_WORDS; idx = idx + 1) begin
                imem[idx]             = 32'h00000013;
                is_branch_target[idx] = 1'b0;
            end
            for (idx = 0; idx < DMEM_WORDS; idx = idx + 1) begin
                advance_prog_lfsr();
                dmem[idx]   = prog_lfsr;
                g_dmem[idx] = prog_lfsr;
            end

            // Boot sequence: x29=0x10000 (D-SRAM), x30=0x20000000 (unmapped), mtvec=0x400
            imem[0]  = enc_u(20'h00010, 5'd29, `OPCODE_LUI);        // LUI x29, 0x10
            imem[1]  = enc_u(20'h20000, 5'd30, `OPCODE_LUI);        // LUI x30, 0x20000
            imem[2]  = enc_i(12'h400, 5'd0, 3'b000, 5'd31, `OPCODE_OP_IMM); // ADDI x31, x0, 0x400
            imem[3]  = enc_csr(`CSR_MTVEC, 5'd31, `CSR_OP_RW, 5'd0); // CSRRW x0, mtvec, x31
            imem[4]  = enc_i(12'h080, 5'd0, 3'b000, 5'd1, `OPCODE_OP_IMM); // ADDI x1, x0, 0x80
            imem[5]  = enc_csr(`CSR_MIE, 5'd1, `CSR_OP_RS, 5'd0);   // CSRRS x0, mie, x1
            imem[6]  = enc_csr(`CSR_MSTATUS, 5'd8, `CSR_OP_RSI, 5'd0); // CSRRSI x0, mstatus, 8

            // Seed initial registers x1..x7 with varied bit patterns
            for (k = 0; k < 7; k = k + 1) begin
                advance_prog_lfsr();
                imem[7 + k] = enc_i(prog_lfsr[11:0], 5'd0, 3'b000, k[4:0] + 5'd1, `OPCODE_OP_IMM);
            end

            // Trap ISR at 0x0400 (word index 256): read mcause/mstatus/mepc, mepc+=4, MRET
            imem[ISR_IDX + 0] = enc_csr(`CSR_MCAUSE,  5'd0, `CSR_OP_RS, 5'd31);
            imem[ISR_IDX + 1] = enc_csr(`CSR_MSTATUS, 5'd0, `CSR_OP_RS, 5'd31);
            imem[ISR_IDX + 2] = enc_csr(`CSR_MEPC,    5'd0, `CSR_OP_RS, 5'd31);
            imem[ISR_IDX + 3] = enc_i(12'd4, 5'd31, 3'b000, 5'd31, `OPCODE_OP_IMM);
            imem[ISR_IDX + 4] = enc_csr(`CSR_MEPC,    5'd31, `CSR_OP_RW, 5'd0);
            imem[ISR_IDX + 5] = 32'h30200073; // MRET

            // Main randomized hazard instruction stream: indices 14 .. 247
            idx = 14;
            while (idx < 246) begin
                advance_prog_lfsr();
                cat = prog_lfsr[3:0];

                // Avoid starting multi-instruction macros across an incoming branch target
                if ((idx >= 242) || is_branch_target[idx + 1]) begin
                    if (cat < 4'd8) begin
                        emit_random_alu(idx);
                    end else if (cat < 4'd13) begin
                        emit_random_mem(idx, 1'b0);
                    end else begin
                        emit_random_csr(idx);
                    end
                    idx = idx + 1;
                end else if (cat < 4'd4) begin
                    // Single ALU op
                    emit_random_alu(idx);
                    idx = idx + 1;
                end else if (cat < 4'd7) begin
                    // Load/Store + immediate dependent ALU/consumer (load-use & FWD_EX/FWD_MEM)
                    rd  = pick_gpr_nz(prog_lfsr >> 4);
                    off = {2'b00, prog_lfsr[15:8], 2'b00};
                    imem[idx]     = enc_i(off, 5'd29, 3'b010, rd, `OPCODE_LOAD);
                    imem[idx + 1] = enc_i(prog_lfsr[27:16], rd, 3'b000, pick_gpr_rd(prog_lfsr >> 20), `OPCODE_OP_IMM);
                    idx = idx + 2;
                end else if (cat == 4'd7 || cat == 4'd8) begin
                    // Back-to-back LW/SW + taken/untaken branch or JAL (mem_stall + redirect collision!)
                    rd  = pick_gpr_nz(prog_lfsr >> 4);
                    rs1 = pick_gpr_src(prog_lfsr >> 9);
                    rs2 = prog_lfsr[14] ? rs1 : pick_gpr_src(prog_lfsr >> 15);
                    emit_random_mem(idx, prog_lfsr[16]);
                    if (prog_lfsr[17] && (idx + 5 < 246)) begin
                        // Forward branch (+2..+4 words)
                        span = (prog_lfsr[19:18] % 3) + 2;
                        tgt  = idx + 1 + span;
                        if (tgt <= 246) begin
                            case (prog_lfsr[22:20])
                                3'd0: f3 = `BR_BEQ;
                                3'd1: f3 = `BR_BNE;
                                3'd2: f3 = `BR_BLT;
                                3'd3: f3 = `BR_BGE;
                                3'd4: f3 = `BR_BLTU;
                                default: f3 = `BR_BGEU;
                            endcase
                            boff = span * 4;
                            imem[idx + 1]         = enc_b(boff, rs2, rs1, f3);
                            is_branch_target[tgt] = 1'b1;
                        end else begin
                            imem[idx + 1] = enc_j(21'd8, rd);
                            is_branch_target[idx + 3] = 1'b1;
                        end
                    end else begin
                        span = (prog_lfsr[19:18] % 3) + 2;
                        tgt  = idx + 1 + span;
                        if (tgt > 246) span = 1;
                        joff = span * 4;
                        imem[idx + 1] = enc_j(joff, rd);
                        is_branch_target[idx + 1 + span] = 1'b1;
                    end
                    idx = idx + 2;
                end else if (cat == 4'd9 && (idx + 4 < 246) && !is_branch_target[idx + 2] && !is_branch_target[idx + 3]) begin
                    // Dependent LW -> ANDI mask -> ADD base -> LW (back-to-back pointer chase)
                    rd  = pick_gpr_nz(prog_lfsr >> 4);
                    rs1 = pick_gpr_nz(prog_lfsr >> 9);
                    off = {2'b00, prog_lfsr[23:16], 2'b00};
                    imem[idx]     = enc_i(off, 5'd29, 3'b010, rd, `OPCODE_LOAD);
                    imem[idx + 1] = enc_i(12'h3FC, rd, 3'b111, rd, `OPCODE_OP_IMM);
                    imem[idx + 2] = enc_r(7'b0000000, 5'd29, rd, 3'b000, rd);
                    imem[idx + 3] = enc_i(12'd0, rd, 3'b010, rs1, `OPCODE_LOAD);
                    idx = idx + 4;
                end else if (cat == 4'd10 && (idx + 14 < 245)) begin
                    // Controlled backward loop (executes 3 iterations; guard against incoming branch targets)
                    loop_len         = (prog_lfsr[7:5] % 5) + 6; // 6..10 instructions
                    loop_start       = idx + 1;
                    loop_end         = loop_start + loop_len;
                    range_has_target = 1'b0;
                    for (k = idx + 1; k <= loop_end + 1; k = k + 1) begin
                        if (is_branch_target[k]) range_has_target = 1'b1;
                    end
                    if (range_has_target) begin
                        emit_random_alu(idx);
                        idx = idx + 1;
                    end else begin
                        imem[idx] = enc_i(12'd3, 5'd0, 3'b000, 5'd28, `OPCODE_OP_IMM);
                        for (k = 0; k < loop_len; k = k + 1) begin
                            advance_prog_lfsr();
                            if ((k + 2 < loop_len) && (prog_lfsr[2:0] == 3'd0)) begin
                                // Forward branch strictly inside loop body
                                max_fwd = loop_end - (loop_start + k);
                                span = (prog_lfsr[4:3] % (max_fwd - 1)) + 1;
                                tgt  = loop_start + k + span;
                                rs1  = pick_gpr_src(prog_lfsr >> 8);
                                rs2  = prog_lfsr[13] ? rs1 : pick_gpr_src(prog_lfsr >> 14);
                                boff = span * 4;
                                imem[loop_start + k]  = enc_b(boff, rs2, rs1, prog_lfsr[16] ? `BR_BEQ : `BR_BNE);
                                is_branch_target[tgt] = 1'b1;
                            end else if (prog_lfsr[2:0] < 3'd5) begin
                                emit_random_alu(loop_start + k);
                            end else if (prog_lfsr[2:0] < 3'd7) begin
                                emit_random_mem(loop_start + k, 1'b0);
                            end else begin
                                emit_random_csr(loop_start + k);
                            end
                        end
                        imem[loop_end]     = enc_i(12'hFFF, 5'd28, 3'b000, 5'd28, `OPCODE_OP_IMM); // ADDI x28, x28, -1
                        boff               = -((loop_len + 1) * 4);
                        imem[loop_end + 1] = enc_b(boff, 5'd28, 5'd0, `BR_BLT); // BLT x0, x28, loop_start
                        idx = loop_end + 2;
                    end
                end else if (cat == 4'd11) begin
                    // AUIPC + JALR (FWD_EX -> JALR, link writeback + follow-up ADDI)
                    rt = pick_gpr_nz(prog_lfsr >> 4);
                    rd = pick_gpr_rd(prog_lfsr >> 9);
                    imem[idx] = enc_u(20'd0, rt, `OPCODE_AUIPC);
                    if (prog_lfsr[15]) begin
                        // Misaligned JALR (+10 -> triggers TRAP_INST_ADDR_MISALIGNED)
                        imem[idx + 1] = enc_i(12'd10, rt, 3'b000, rd, `OPCODE_JALR);
                    end else begin
                        imem[idx + 1] = enc_i(12'd8, rt, 3'b000, rd, `OPCODE_JALR);
                    end
                    idx = idx + 2;
                end else if (cat == 4'd12) begin
                    // CSR op + immediate consumer (FWD_EX WB_SRC_CSR) or back-to-back CSR (Rule F1)
                    emit_random_csr(idx);
                    if (prog_lfsr[24]) begin
                        rd = imem[idx][11:7];
                        imem[idx + 1] = enc_i(12'd5, rd, 3'b000, pick_gpr_rd(prog_lfsr >> 25), `OPCODE_OP_IMM);
                    end else begin
                        emit_random_csr(idx + 1);
                    end
                    idx = idx + 2;
                end else begin
                    // Controlled traps, FENCE, WFI
                    case (prog_lfsr[7:5])
                        3'd0: imem[idx] = 32'h00000073; // ECALL
                        3'd1: imem[idx] = 32'h0FF0000F; // FENCE
                        3'd2: imem[idx] = 32'h10500073; // WFI
                        3'd3: imem[idx] = enc_i(12'h003, 5'd29, 3'b010, pick_gpr_rd(prog_lfsr >> 8), `OPCODE_LOAD); // Misaligned LW
                        3'd4: imem[idx] = enc_s(12'h002, pick_gpr_src(prog_lfsr >> 8), 5'd29, 3'b010); // Misaligned SW
                        3'd5: imem[idx] = enc_i({4'd0, prog_lfsr[15:8]}, 5'd30, 3'b010, pick_gpr_rd(prog_lfsr >> 16), `OPCODE_LOAD); // Unmapped LW (0x2000_00xx)
                        3'd6: imem[idx] = enc_s({4'd0, prog_lfsr[15:8]}, pick_gpr_src(prog_lfsr >> 16), 5'd30, 3'b010); // Unmapped SW (0x2000_00xx)
                        default: imem[idx] = 32'hFFFFFFFF; // Illegal inst
                    endcase
                    idx = idx + 1;
                end
            end

            // Round completion sentinel
            imem[HALT_IDX - 2] = 32'h00000013;
            imem[HALT_IDX - 1] = 32'h00000013;
            imem[HALT_IDX]     = 32'h00000063; // BEQ x0, x0, 0
        end
    endtask

    // =========================================================================
    // Main Simulation Sequence Across Multiple Randomized Rounds
    // =========================================================================

    initial begin
        clk                       = 1'b0;
        rst_n                     = 1'b0;
        init_prog_seed            = 32'h5A17_9C3B;
        init_wb_seed              = 32'hDEAD_BEEF;
        if ($value$plusargs("PROG_SEED=%h", init_prog_seed)) begin
            if (init_prog_seed == 32'd0) init_prog_seed = 32'h5A17_9C3B;
        end
        if ($value$plusargs("WB_SEED=%h", init_wb_seed)) begin
            if (init_wb_seed == 32'd0) init_wb_seed = 32'hDEAD_BEEF;
        end
        prog_lfsr                 = init_prog_seed;
        wb_lfsr                   = init_wb_seed;
        total_cycles              = 0;
        total_retired             = 0;
        total_wb_txns             = 0;
        total_wb_stall_cycles     = 0;
        total_traps               = 0;
        total_misaligned_traps    = 0;
        total_access_fault_traps  = 0;
        total_ecall_traps         = 0;
        total_illegal_traps       = 0;
        total_inst_misalign_traps = 0;
        total_mrets               = 0;
        total_branches_retired    = 0;
        total_loads_retired       = 0;
        total_stores_retired      = 0;
        total_csr_retired         = 0;
        errors                    = 0;
        round_done                = 1'b1;

        $display("============================================================");
        $display("FUZZER START (%0d Rounds) | prog_seed=0x%08h wb_seed=0x%08h",
                 NUM_ROUNDS, init_prog_seed, init_wb_seed);
        $display("============================================================");

        for (round_idx = 1; round_idx <= NUM_ROUNDS; round_idx = round_idx + 1) begin
            @(negedge clk);
            rst_n        = 1'b0;
            round_cycles = 0;
            round_done   = 1'b0;

            golden_reset();
            build_round_program(round_idx);

            @(posedge clk);
            @(posedge clk);
            @(negedge clk);
            rst_n = 1'b1;

            while (!round_done && (round_cycles < MAX_CYCLES_PER_ROUND)) begin
                @(posedge clk);
            end

            if (!round_done) begin
                $display("[FAIL][TIMEOUT] Round %0d stalled/hung after %0d cycles (g_pc=0x%08h, dut_wb_pc=0x%08h)",
                         round_idx, round_cycles, g_pc, retire_pc);
                errors = errors + 1;
                $fatal(1);
            end
        end

        if (total_cycles < 5000 || total_retired < 1500) begin
            $display("[FAIL][COVERAGE] Insufficient fuzz depth: cycles=%0d retired=%0d",
                     total_cycles, total_retired);
            errors = errors + 1;
            $fatal(1);
        end

        $display("============================================================");
        $display("FUZZER EXECUTION SUMMARY (%0d Randomized Rounds)", NUM_ROUNDS);
        $display("  Seeds:                     prog_seed=0x%08h wb_seed=0x%08h",
                 init_prog_seed, init_wb_seed);
        $display("============================================================");
        $display("  Cycles simulated:          %0d", total_cycles);
        $display("  Instructions retired:      %0d", total_retired);
        $display("  Wishbone transactions:     %0d", total_wb_txns);
        $display("  Wishbone stall cycles:     %0d", total_wb_stall_cycles);
        $display("  Branches retired:          %0d", total_branches_retired);
        $display("  Loads retired:             %0d", total_loads_retired);
        $display("  Stores retired:            %0d", total_stores_retired);
        $display("  CSR instructions retired:  %0d", total_csr_retired);
        $display("  Total traps handled (MRET):%0d (%0d MRETs)", total_traps, total_mrets);
        $display("    - Misaligned load/store: %0d", total_misaligned_traps);
        $display("    - Access fault (bus err):%0d", total_access_fault_traps);
        $display("    - Inst addr misaligned:  %0d", total_inst_misalign_traps);
        $display("    - ECALL (M-mode):        %0d", total_ecall_traps);
        $display("    - Illegal instruction:   %0d", total_illegal_traps);
        $display("============================================================");
        $display("[FUZZER VERIFICATION PASSED] %0d cycles, %0d retired, %0d traps. Errors: %0d",
                 total_cycles, total_retired, total_traps, errors);
        $display("============================================================");
        $finish;
    end

endmodule
