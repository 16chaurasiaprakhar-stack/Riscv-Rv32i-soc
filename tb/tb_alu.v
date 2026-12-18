`timescale 1ns / 1ps
`include "rv32i_defs.vh"

module tb_alu;

    reg  [31:0] a;
    reg  [31:0] b;
    reg  [3:0]  alu_op;
    wire [31:0] result;
    wire        zero;

    integer errors = 0;

    alu dut (
        .a_i(a),
        .b_i(b),
        .alu_op_i(alu_op),
        .result_o(result),
        .zero_o(zero)
    );

    task check_res(input [31:0] expected, input [127:0] op_name);
        begin
            #1;
            if (result !== expected) begin
                $display("[FAIL] %0s: A=0x%08h, B=0x%08h -> Got 0x%08h, Expected 0x%08h",
                         op_name, a, b, result, expected);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        $dumpfile("tb_alu.vcd");
        $dumpvars(0, tb_alu);

        // ADD
        a = 32'd15; b = 32'd27; alu_op = `ALU_ADD;
        check_res(32'd42, "ADD basic");

        a = 32'hFFFFFFFF; b = 32'd1; alu_op = `ALU_ADD;
        check_res(32'd0, "ADD wrap");

        // SUB
        a = 32'd100; b = 32'd42; alu_op = `ALU_SUB;
        check_res(32'd58, "SUB basic");

        a = 32'd0; b = 32'd1; alu_op = `ALU_SUB;
        check_res(32'hFFFFFFFF, "SUB neg");

        // SLL
        a = 32'h00000001; b = 32'd4; alu_op = `ALU_SLL;
        check_res(32'h00000010, "SLL");

        // SLT (Signed)
        a = -32'd5; b = 32'd2; alu_op = `ALU_SLT;
        check_res(32'd1, "SLT signed negative vs positive");

        a = 32'd5; b = -32'd2; alu_op = `ALU_SLT;
        check_res(32'd0, "SLT signed positive vs negative");

        // SLTU (Unsigned)
        a = 32'hFFFFFFFF; b = 32'd10; alu_op = `ALU_SLTU;
        check_res(32'd0, "SLTU large unsigned vs small");

        a = 32'd5; b = 32'd10; alu_op = `ALU_SLTU;
        check_res(32'd1, "SLTU small vs large");

        // XOR, OR, AND
        a = 32'hAA55FF00; b = 32'hFF00FF00; alu_op = `ALU_XOR;
        check_res(32'h55550000, "XOR");

        a = 32'hAA550000; b = 32'h0000FF00; alu_op = `ALU_OR;
        check_res(32'hAA55FF00, "OR");

        a = 32'hFFFF0000; b = 32'hFF00FF00; alu_op = `ALU_AND;
        check_res(32'hFF000000, "AND");

        // SRL & SRA
        a = 32'hF0000000; b = 32'd4; alu_op = `ALU_SRL;
        check_res(32'h0F000000, "SRL logical");

        a = 32'hF0000000; b = 32'd4; alu_op = `ALU_SRA;
        check_res(32'hFF000000, "SRA arithmetic sign extend");

        #5;
        if (errors == 0) begin
            $display("[ALU VERIFICATION PASSED] All tests clean. Errors: 0");
        end else begin
            $display("[ALU VERIFICATION FAILED] Errors encountered: %0d", errors);
            $fatal(1);
        end
        $finish;
    end

endmodule
