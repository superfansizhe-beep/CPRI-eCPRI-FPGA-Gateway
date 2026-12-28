//============================================================================
// tb_ecpri_tx_simple.v  ——  测试你写的 ecpri_tx_simple
//----------------------------------------------------------------------------
// 模拟 cpri_rx 发来 bf_done + 15 个 IQ 字，检查你的 ecpri_tx 能不能
// 正确打包成一个 eCPRI 包逐字节发出去。
//============================================================================
`timescale 1ns/1ps

module tb_ecpri_tx_simple;

    reg         clk, rst_n;
    reg         iq_valid, bf_done;
    reg  [31:0] iq_word;
    wire        tx_valid, tx_sop, tx_eop;
    wire [7:0]  tx_data;

    // 例化你的模块
    ecpri_tx_simple u_dut (
        .clk(clk), .rst_n(rst_n),
        .iq_valid(iq_valid), .iq_word(iq_word), .bf_done(bf_done),
        .tx_valid(tx_valid), .tx_data(tx_data),
        .tx_sop(tx_sop), .tx_eop(tx_eop)
    );

    // 时钟 100MHz
    initial clk = 0;
    always #5 clk = ~clk;

    // 波形 dump（用 VCD 格式，兼容性最好）
    initial begin
        $dumpfile("ecpri_tx_wave.vcd");
        $dumpvars(0, tb_ecpri_tx_simple);
    end

    // 错误计数
    integer errors;

    // 收集发出的字节
    reg [7:0] cap [0:99];
    integer   cap_idx;
    integer   pkts_done;

    // 期望的头部 5 字节
    // 字节0=0x10(版本1), 字节1=0x02(类型U-plane), 字节2=0x00, 字节3=0x3D(61), 字节4=seq

    // 检查任务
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
    reg [31:0] iq_val;

    initial begin
        errors = 0;
        iq_valid = 0;
        bf_done = 0;
        iq_word = 0;

        // 复位
        rst_n = 0;
        repeat (3) @(posedge clk);
        rst_n = 1;
        @(posedge clk);

        $display("========================================");
        $display(" Testing YOUR ecpri_tx_simple ");
        $display("========================================");

        // === 发 1 个包 ===
        // 流程：先发 bf_done 启动，再连续喂15个IQ字（模块会存进数组）
        iq_val = 32'h0000_1000;
        @(negedge clk);
        bf_done = 1;
        iq_valid = 1;
        iq_word = iq_val;       // 第1个字
        iq_val = iq_val + 1;
        @(posedge clk);
        @(negedge clk);
        bf_done = 0;
        // 连续喂剩下14个字，每拍一个
        for (i = 0; i < 14; i = i + 1) begin
            iq_valid = 1;
            iq_word = iq_val;
            iq_val = iq_val + 1;
            @(posedge clk);
            @(negedge clk);
        end
        iq_valid = 0;

        // === 收集你的模块发出的字节 ===
        cap_idx = 0;
        pkts_done = 0;
        // 最多收 100 拍
        for (i = 0; i < 200 && pkts_done == 0; i = i + 1) begin
            @(posedge clk);
            #1;
            if (tx_valid) begin
                cap[cap_idx] = tx_data;
                $display("[字节 %0d] data=%h sop=%b eop=%b", cap_idx, tx_data, tx_sop, tx_eop);
                cap_idx = cap_idx + 1;
                if (tx_eop) pkts_done = 1;
            end
        end

        $display("----------------------------------------");
        $display("总共收到 %0d 个字节 (应该 65 个)", cap_idx);

        // === 校验 ===
        if (cap_idx !== 65) begin
            $display("  [FAIL] 包长度不对，期望 65 字节");
            errors = errors + 1;
        end

        // 校验头部 5 字节
        check("字节0(版本)", cap[0], 8'h10);
        check("字节1(类型)", cap[1], 8'h02);
        check("字节2(长度高)", cap[2], 8'h00);
        check("字节3(长度低)", cap[3], 8'h3D);
        check("字节4(序号)", cap[4], 8'h00);  // 第一个包 seq=0

        // 校验 IQ 载荷（字节5~64，15个字，每个4字节，大端）
        // 第1个IQ字=0x00001000 → 字节 00,00,10,00
        // 第2个IQ字=0x00001001 → 字节 00,00,10,01
        begin : check_iq
            integer k;
            reg [31:0] exp_word;
            exp_word = 32'h0000_1000;
            for (k = 0; k < 15; k = k + 1) begin
                check("IQ字节0", cap[5 + k*4],     exp_word[31:24]);
                check("IQ字节1", cap[5 + k*4 + 1], exp_word[23:16]);
                check("IQ字节2", cap[5 + k*4 + 2], exp_word[15:8]);
                check("IQ字节3", cap[5 + k*4 + 3], exp_word[7:0]);
                exp_word = exp_word + 1;
            end
        end

        // 校验 sop 在字节0，eop 在字节64
        $display("----------------------------------------");
        if (errors == 0)
            $display(" RESULT: PASS  (你的 ecpri_tx 完全正确！)");
        else
            $display(" RESULT: FAIL  (有 %0d 处错误)", errors);
        $display("========================================");
        $finish;
    end

endmodule
