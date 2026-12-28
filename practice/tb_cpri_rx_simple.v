//============================================================================
// tb_cpri_rx_simple.v  ——  测试你写的 cpri_rx_simple
//----------------------------------------------------------------------------
// 模拟传送带送来 2 列火车（每个 16 箱），自动检查你的模块拆得对不对。
// 检查内容：
//   1. 每列火车的第 0 箱：bf_strobe 应该拉高，ctrl_nibble 应该 = 货的低4位
//   2. 每列火车的第 1~15 箱：iq_word_valid 应该拉高，iq_word 应该 = 货
//   3. 第 0 箱时 iq_word_valid 应该是 0（不是通话信号）
//============================================================================
`timescale 1ns/1ps

module tb_cpri_rx_simple;

    reg         clk, rst_n, line_valid;
    reg  [31:0] line_data;
    wire        bf_strobe, iq_word_valid, bf_done;
    wire [3:0]  ctrl_nibble;
    wire [31:0] iq_word;

    // 例化你的模块
    cpri_rx_simple u_dut (
        .clk(clk), .rst_n(rst_n),
        .line_valid(line_valid), .line_data(line_data),
        .bf_strobe(bf_strobe), .ctrl_nibble(ctrl_nibble),
        .iq_word_valid(iq_word_valid), .iq_word(iq_word),
        .bf_done(bf_done)
    );

    // 产生时钟：每 5ns 翻转一次 → 周期 10ns（100MHz）
    initial clk = 0;
    always #5 clk = ~clk;

    // 统计错误数
    integer errors;

    // 检查任务：期望某信号 = 某值，不对就报错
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

    // 主流程
    integer i;
    reg [31:0] cargo;   // 当前往传送带上放的"货"

    initial begin
        errors = 0;
        line_valid = 0;
        line_data = 0;

        // 复位
        rst_n = 0;
        repeat (3) @(posedge clk);
        rst_n = 1;
        @(posedge clk);

        $display("========================================");
        $display(" Testing YOUR cpri_rx_simple ");
        $display("========================================");

        // === 送 2 列火车，每列 16 箱 ===
        cargo = 32'h0000_1000;   // 货从 0x1000 开始递增

        for (i = 0; i < 32; i = i + 1) begin    // 32 箱 = 2 列火车
            @(negedge clk);                      // 下降沿放货（上升沿被采样）
            line_valid = 1;
            line_data = cargo;

            // 上升沿后检查你的模块反应
            @(posedge clk);
            #1;   // 稍等一点让输出稳定

            if (i % 16 == 0) begin
                // 第 0 箱：应该是控制字
                $display("[Box %0d (控制字)] bf_strobe=%b ctrl_nibble=%h iq_word_valid=%b bf_done=%b",
                         i, bf_strobe, ctrl_nibble, iq_word_valid, bf_done);
                check("Box0 bf_strobe",    bf_strobe,    1'b1);
                check("Box0 iq_word_valid", iq_word_valid, 1'b0);  // 控制字不是IQ
                check("Box0 ctrl_nibble",  ctrl_nibble,  cargo[3:0]);
            end else begin
                // 第 1~15 箱：应该是 IQ
                if (i <= 17 || i == 31) begin  // 只打印头尾，避免刷屏
                    $display("[Box %0d (IQ)] bf_strobe=%b iq_word_valid=%b iq_word=%h bf_done=%b",
                             i, bf_strobe, iq_word_valid, iq_word, bf_done);
                end
                check("BoxIQ bf_strobe",    bf_strobe,    1'b0);  // IQ箱不该有bf_strobe
                check("BoxIQ iq_word_valid", iq_word_valid, 1'b1);
                check("BoxIQ iq_word",      iq_word,      cargo);
            end

            // 检查 bf_done：只有在第 15 箱（每列最后一箱）时才该是 1
            if (i % 16 == 15)
                check("Box15 bf_done", bf_done, 1'b1);   // 最后一箱该拉高
            else
                check("bf_done不该亮", bf_done, 1'b0);   // 其他箱该是0

            cargo = cargo + 1;
        end

        // === 关键测试：停货后，iq_word_valid 不该残留为 1 ===
        // （这就是之前"编假货"bug 的核心检测）
        @(negedge clk);
        line_valid = 0;        // 传送带停了！
        @(posedge clk);
        #1;
        $display("[停货测试] line_valid=0 → iq_word_valid=%b (应为0,否则=编假货bug)",
                 iq_word_valid);
        check("停货后iq_word_valid残留", iq_word_valid, 1'b0);
        @(negedge clk);

        $display("----------------------------------------");
        if (errors == 0)
            $display(" RESULT: PASS  (你的代码完全正确！)");
        else
            $display(" RESULT: FAIL  (有 %0d 处错误)", errors);
        $display("========================================");
        $finish;
    end

endmodule
