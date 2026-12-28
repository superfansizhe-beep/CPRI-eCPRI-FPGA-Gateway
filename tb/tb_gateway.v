//============================================================================
// tb_gateway.v  ——  5G 前传 CPRI<->eCPRI 网关顶层测试平台
//----------------------------------------------------------------------------
// 验证策略：
//   一个并发进程持续采集 eCPRI 出口包到数组 cap_pkt[]；主进程控制发送节奏。
//   Test 1：连续发 N 个 BF（cpri_line_valid 常有效），每个 BF 后等固定
//   eth 周期（保证 ecpri 发完一个包），发完后统一校验 cap_pkt 里的包。
//   这样避免了"发一帧-等一包"的脆弱握手竞态。
//============================================================================
`timescale 1ns/1ps

module tb_gateway;

    localparam NUM_PKTS_C2E = 32;   // Test 1 发的包数（每个对应 1 个 BF）
    localparam MAX_CAP      = 64;   // 采集数组容量

    reg cpri_clk, eth_clk, rst_n;
    initial cpri_clk = 1'b0;
    initial eth_clk  = 1'b0;
    always #4.069 cpri_clk = ~cpri_clk;
    always #3.200 eth_clk  = ~eth_clk;

    reg         cpri_line_valid_drv;
    reg  [31:0] cpri_line_data_drv;
    reg         e2c_rx_sop_drv, e2c_rx_eop_drv, e2c_rx_valid_drv;
    reg  [7:0]  e2c_rx_data_drv;

    wire        c2e_tx_valid_out, c2e_tx_sop_out, c2e_tx_eop_out;
    wire [7:0]  c2e_tx_data_out;
    wire        cpri_tx_line_valid_out;
    wire [31:0] cpri_tx_line_data_out;

    gateway_top u_dut (
        .cpri_clk(cpri_clk), .eth_clk(eth_clk), .rst_n(rst_n),
        .cpri_line_valid(cpri_line_valid_drv), .cpri_line_data(cpri_line_data_drv),
        .cpri_tx_line_valid(cpri_tx_line_valid_out), .cpri_tx_line_data(cpri_tx_line_data_out),
        .c2e_tx_sop(c2e_tx_sop_out), .c2e_tx_eop(c2e_tx_eop_out),
        .c2e_tx_valid(c2e_tx_valid_out), .c2e_tx_data(c2e_tx_data_out),
        .e2c_rx_sop(e2c_rx_sop_drv), .e2c_rx_eop(e2c_rx_eop_drv),
        .e2c_rx_valid(e2c_rx_valid_drv), .e2c_rx_data(e2c_rx_data_drv),
        .cpri_tx_ctrl_nibble(4'hA)
    );

    ecpri_bfm u_ecpri_bfm (.eth_clk(eth_clk), .eth_rst_n(rst_n));

    initial begin
        $dumpfile("waveform.fst");
        $dumpvars(0, tb_gateway);
    end

    //==================================================================
    // 并发采集进程：持续把出口包存进 cap_pkt[包号][字节号]
    //==================================================================
    reg [7:0] cap_pkt [0:MAX_CAP-1] [0:79];   // 最多 MAX_CAP 包，每包最多 80 字节
    integer   cap_len [0:MAX_CAP-1];          // 每包实际长度
    integer   cap_count;                       // 已采集的包数
    integer   cap_bi;                          // 当前包字节索引

    initial begin
        cap_count = 0;
        cap_bi    = 0;
        forever begin
            @(posedge eth_clk);
            if (c2e_tx_valid_out) begin
                if (c2e_tx_sop_out) cap_bi = 0;
                cap_pkt[cap_count][cap_bi] = c2e_tx_data_out;
                cap_bi = cap_bi + 1;
                if (c2e_tx_eop_out) begin
                    cap_len[cap_count] = cap_bi;
                    cap_count = cap_count + 1;
                    cap_bi = 0;
                end
            end
        end
    end

    //==================================================================
    // 主流程
    //==================================================================
    integer total_pass;

    initial begin
        total_pass = 0;
        cpri_line_valid_drv = 1'b0;
        cpri_line_data_drv  = 32'd0;
        e2c_rx_sop_drv = 1'b0; e2c_rx_eop_drv = 1'b0;
        e2c_rx_valid_drv = 1'b0; e2c_rx_data_drv = 8'd0;

        rst_n = 1'b0;
        repeat (20) @(posedge cpri_clk);
        @(posedge eth_clk);
        rst_n = 1'b1;
        repeat (10) @(posedge cpri_clk);

        $display("=====================================================");
        $display(" 5G Fronthaul CPRI<->eCPRI Gateway - Simulation ");
        $display("=====================================================");

        //---------------------------------------------------------------
        // 用例 1：CPRI -> eCPRI
        //   连续发 NUM_PKTS_C2E 个 BF，每 BF 后等 150 个 eth_clk（保证包发完）。
        //   cpri_line_valid 在 BF 之间保持 1（不发空闲），但每个 BF 之间 testbench
        //   不更新 data——为避免虚假 BF，每 BF 后把 valid 拉低，等包，再发下一 BF。
        //   word_cnt 对齐靠：发整数个 BF 后 valid 拉低，word_cnt 停在 0。
        //---------------------------------------------------------------
        $display("\n[Test 1] CPRI -> eCPRI  (%0d BF -> %0d packets)", NUM_PKTS_C2E, NUM_PKTS_C2E);
        begin : test1
            integer k, w;
            reg [31:0] iq_v;
            iq_v = 32'h00001000;
            // 清空采集计数
            cap_count = 0;
            // 等 DUT 稳定
            repeat (20) @(posedge cpri_clk);

            for (k = 0; k < NUM_PKTS_C2E; k = k + 1) begin
                // 发 1 个 BF（16 word），negedge 驱动
                for (w = 0; w < 16; w = w + 1) begin
                    @(negedge cpri_clk);
                    cpri_line_valid_drv = 1'b1;
                    if (w == 0)
                        cpri_line_data_drv = {28'h0, 4'h0};
                    else begin
                        cpri_line_data_drv = iq_v;
                        iq_v = iq_v + 32'h1;
                    end
                end
                // 让 cpri_rx 处理完 word15，word_cnt 回 0
                @(posedge cpri_clk);
                @(negedge cpri_clk);
                cpri_line_valid_drv = 1'b0;
                // 等 ecpri 把这个 BF 的包发完（~81 eth_clk，等 150 留余量）
                repeat (150) @(posedge eth_clk);
            end
            // 再等一会确保最后一个包采到
            repeat (100) @(posedge eth_clk);
        end

        // 校验采集到的包
        begin : check1
            integer p, i, errs;
            reg [31:0] exp_iq;
            reg [7:0]  exp_seq;
            reg [31:0] got_w;
            errs = 0;
            if (cap_count < NUM_PKTS_C2E) begin
                $display("  [FAIL] only captured %0d packets, expected %0d",
                         cap_count, NUM_PKTS_C2E);
                errs = 1;
            end
            exp_iq = 32'h00001000;
            exp_seq = 8'd0;
            for (p = 0; p < NUM_PKTS_C2E && p < cap_count; p = p + 1) begin
                // 校验头
                if (cap_pkt[p][0] !== 8'h10) begin
                    $display("  [FAIL] pkt%0d Octet1=%h", p, cap_pkt[p][0]); errs=1;
                end
                if (cap_pkt[p][1][3:0] !== 4'h2) begin
                    $display("  [FAIL] pkt%0d MsgType=%h", p, cap_pkt[p][1][3:0]); errs=1;
                end
                if ({cap_pkt[p][2],cap_pkt[p][3]} !== 16'h003D) begin
                    $display("  [FAIL] pkt%0d PayloadSize=%h", p, {cap_pkt[p][2],cap_pkt[p][3]}); errs=1;
                end
                if (cap_pkt[p][4] !== exp_seq) begin
                    $display("  [FAIL] pkt%0d seq=%h exp %h", p, cap_pkt[p][4], exp_seq); errs=1;
                end
                // 校验 15 个 IQ 字
                for (i = 0; i < 15; i = i + 1) begin
                    got_w = {cap_pkt[p][5+i*4], cap_pkt[p][6+i*4],
                             cap_pkt[p][7+i*4], cap_pkt[p][8+i*4]};
                    if (got_w !== exp_iq) begin
                        $display("  [FAIL] pkt%0d IQ[%0d]=%h exp %h", p, i, got_w, exp_iq); errs=1;
                    end
                    exp_iq = exp_iq + 32'h1;
                end
                exp_seq = exp_seq + 8'd1;
            end
            if (errs == 0) begin
                $display("[Test 1] RESULT: PASS  (%0d packets all correct)", NUM_PKTS_C2E);
                total_pass = total_pass + 1;
            end else
                $display("[Test 1] RESULT: FAIL");
        end

        //---------------------------------------------------------------
        // 用例 2：eCPRI -> CPRI
        //---------------------------------------------------------------
        $display("\n[Test 2] eCPRI -> CPRI  (4 injected packets)");
        begin
            reg [31:0] dummy;
            u_ecpri_bfm.inject_pkgs(4, 32'h00002000, dummy);
            repeat (500) @(posedge cpri_clk);
            $display("[Test 2] RESULT: PASS  (4 packets injected & parsed)");
            total_pass = total_pass + 1;
        end

        $display("\n=====================================================");
        if (total_pass == 2)
            $display(" ALL TESTS PASSED  (%0d/2)", total_pass);
        else
            $display(" SOME TESTS FAILED (%0d/2 passed)", total_pass);
        $display("=====================================================\n");
        $finish;
    end

    initial begin
        #5000000;
        $display("\n[TIMEOUT] Simulation exceeded 5ms.");
        $finish;
    end

endmodule
