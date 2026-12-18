`timescale 1ns / 1ps

module tb_regfile;

    reg         clk;
    reg         rst_n;
    reg  [4:0]  rs1_addr;
    wire [31:0] rs1_data;
    reg  [4:0]  rs2_addr;
    wire [31:0] rs2_data;
    reg         reg_write;
    reg  [4:0]  rd_addr;
    reg  [31:0] rd_data;

    integer errors = 0;

    regfile dut (
        .clk(clk),
        .rst_n(rst_n),
        .rs1_addr_i(rs1_addr),
        .rs1_data_o(rs1_data),
        .rs2_addr_i(rs2_addr),
        .rs2_data_o(rs2_data),
        .reg_write_i(reg_write),
        .rd_addr_i(rd_addr),
        .rd_data_i(rd_data)
    );

    always #5 clk = ~clk;

    initial begin
        $dumpfile("tb_regfile.vcd");
        $dumpvars(0, tb_regfile);

        clk = 0;
        rst_n = 0;
        rs1_addr = 0;
        rs2_addr = 0;
        reg_write = 0;
        rd_addr = 0;
        rd_data = 0;

        #15 rst_n = 1;

        // Test 1: Write to x1 and x2
        @(posedge clk);
        reg_write = 1;
        rd_addr = 5'd1;
        rd_data = 32'hDEADBEEF;

        @(posedge clk);
        rd_addr = 5'd2;
        rd_data = 32'hCAFE1234;

        @(posedge clk);
        reg_write = 0;
        rs1_addr = 5'd1;
        rs2_addr = 5'd2;
        #1;
        if (rs1_data !== 32'hDEADBEEF || rs2_data !== 32'hCAFE1234) begin
            $display("[FAIL] Read x1/x2 mismatch: x1=0x%08h, x2=0x%08h", rs1_data, rs2_data);
            errors = errors + 1;
        end

        // Test 2: Attempt to write x0
        @(posedge clk);
        reg_write = 1;
        rd_addr = 5'd0;
        rd_data = 32'hFFFFFFFF;

        @(posedge clk);
        reg_write = 0;
        rs1_addr = 5'd0;
        #1;
        if (rs1_data !== 32'd0) begin
            $display("[FAIL] x0 was modified! Got 0x%08h", rs1_data);
            errors = errors + 1;
        end

        // Test 3: Same-cycle write and read forwarding
        @(posedge clk);
        reg_write = 1;
        rd_addr = 5'd5;
        rd_data = 32'h55AA55AA;
        rs1_addr = 5'd5;
        #1;
        if (rs1_data !== 32'h55AA55AA) begin
            $display("[FAIL] Same-cycle RF bypass failed. Got 0x%08h", rs1_data);
            errors = errors + 1;
        end

        @(posedge clk);
        reg_write = 0;

        #10;
        if (errors == 0) begin
            $display("[REGFILE VERIFICATION PASSED] All tests clean. Errors: 0");
        end else begin
            $display("[REGFILE VERIFICATION FAILED] Errors encountered: %0d", errors);
            $fatal(1);
        end
        $finish;
    end

endmodule
