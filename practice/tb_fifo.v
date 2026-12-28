`timescale 1ns/1ps
module tb_fifo;
    reg         clk, rst_n, wr_en, rd_en;
    reg  [7:0]  wr_data;
    wire [7:0]  rd_data;
    wire        empty, full;

    fifo_simple #(.DATA_W(8), .ADDR_W(3)) u_dut (
        .clk(clk), .rst_n(rst_n),
        .wr_en(wr_en), .wr_data(wr_data),
        .rd_en(rd_en),
        .empty(empty), .full(full),
        .rd_data(rd_data)
    );

    initial clk = 0;
    always #5 clk = ~clk;

    integer errors;
    task check;
        input [127:0] name;
        input [31:0]  got;
        input [31:0]  exp;
        begin
            if (got !== exp) begin
                $display("  [FAIL] %s : got %h, expected %h", name, got, exp);
                errors = errors + 1;
            end
        end
    endtask

    integer i;
    initial begin
        errors = 0;
        wr_en = 0; rd_en = 0; wr_data = 0;
        rst_n = 0; repeat(3) @(posedge clk); rst_n = 1;
        @(posedge clk);

        $display("========================================");
        $display(" Testing YOUR fifo_simple ");
        $display("========================================");

        // === 测试1：复位后应该是空的 ===
        $display("[测试1] 复位后 empty 应该=1");
        check("复位后empty", empty, 1'b1);

        // === 测试2：写 5 个数据 ===
        $display("[测试2] 写 5 个数据 (0x11,0x22,0x33,0x44,0x55)");
        for (i = 0; i < 5; i = i + 1) begin
            @(negedge clk);
            wr_en = 1;
            wr_data = 8'h11 * (i + 1);   // 11,22,33,44,55
        end
        @(negedge clk);
        wr_en = 0;
        #1;
        check("写了5个后empty", empty, 1'b0);   // 不该空
        check("写了5个后full",  full,  1'b0);   // 不该满

        // === 测试3：读 2 个，检查先进先出 ===
        $display("[测试3] 读 2 个，应该是 0x11 和 0x22（先进先出）");
        // 读之前先确认当前数据是第一个（0x11）
        @(negedge clk); #1;
        check("第1次读", rd_data, 8'h11);
        rd_en = 1;
        @(posedge clk);   // 这个沿让 rd_ptr +1，数据变成下一个
        @(negedge clk); #1;
        check("第2次读", rd_data, 8'h22);
        rd_en = 1;
        @(posedge clk);
        @(negedge clk); rd_en = 0;

        // === 测试4：再写满（8个格子，里面还剩3个，能再写5个） ===
        $display("[测试4] 写到满");
        for (i = 0; i < 5; i = i + 1) begin
            @(negedge clk);
            wr_en = 1;
            wr_data = 8'hAA;
        end
        @(negedge clk);
        wr_en = 0;
        #1;
        check("写满后full", full, 1'b1);

        // === 测试5：满了再写，应该写不进去 ===
        $display("[测试5] 满了还写，应该被挡住");
        @(negedge clk);
        wr_en = 1; wr_data = 8'hFF;
        @(posedge clk); @(negedge clk);
        wr_en = 0;
        #1;
        check("满了还写full仍为1", full, 1'b1);

        // === 测试6：全读出来 ===
        $display("[测试6] 全读出来，最后应该空");
        @(negedge clk); rd_en = 1;
        for (i = 0; i < 8; i = i + 1) begin
            @(posedge clk);
        end
        @(negedge clk); rd_en = 0;
        #1;
        check("全读完后empty", empty, 1'b1);

        $display("----------------------------------------");
        if (errors == 0)
            $display(" RESULT: PASS  (你的 FIFO 完全正确！)");
        else
            $display(" RESULT: FAIL  (有 %0d 处错误)", errors);
        $display("========================================");
        $finish;
    end
endmodule
