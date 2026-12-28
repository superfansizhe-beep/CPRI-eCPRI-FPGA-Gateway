//============================================================================
// cpri_bfm.v   【参考用 / 当前未参与编译】
//----------------------------------------------------------------------------
// 注：当前 tb_gateway.v 用内联的 send_one_bf / check_one_pkt 任务，不再例化
// 本模块。本文件保留作为「BFM(总线功能模型) 写法」的参考模板，供你扩展时
// 复用（比如做 CPRI 侧回环测试、连续 HF 灌入测试时）。
//
// CPRI 线侧激励/采集 BFM（总线功能模型）。
//
// 作 TX（驱动 DUT 的 cpri_rx 输入）：按 BF 节奏生成 word0(控制字) +
// word1..15(IQ 斜坡/计数)，每个 HF=256 BF。
// 作 RX（采集 DUT 的 cpri_tx 输出）：逐 BF 采集，校验控制字与 IQ。
//
// IQ 内容约定：本 BFM 用「全局递增计数器」填充每个 IQ 字，从 testbench
// 指定起始值起每个字 +1，便于对端逐字比对。控制字 nibble 也用一个计数器，
// 便于校验回环。
//============================================================================
module cpri_bfm (
    input  wire        cpri_clk,
    input  wire        cpri_rst_n
);

    //==================================================================
    // TX 任务：发 N 个超超帧(HF)。每个 HF = 256 BF，每个 BF = 16 word。
    // IQ 字从 start_iq 起，每字 +1（跨 BF 连续递增）。
    //==================================================================
    task tx_run;
        input [15:0] num_hf;        // 要发的超超帧数
        input [31:0] start_iq;      // IQ 起始值
        output reg [31:0] end_iq;   // 发完后下一个 IQ 值（便于链式）
        integer hf, bf, w;
        reg [31:0] iq_val;
        reg [3:0]  nibble_val;
        reg [31:0] word_out;
        begin
        iq_val     = start_iq;
        nibble_val = 4'h0;
        for (hf = 0; hf < num_hf; hf = hf + 1) begin
            for (bf = 0; bf < 256; bf = bf + 1) begin
                for (w = 0; w < 16; w = w + 1) begin
                    // 先准备好数据（在时钟下降沿驱动，确保上升沿被 DUT 正确采样）
                    @(negedge cpri_clk);
                    if (w == 0) begin
                        // 控制字 word0：[3:0]=nibble
                        word_out = {28'h0, nibble_val};
                        nibble_val = nibble_val + 4'h1;
                    end else begin
                        word_out = iq_val;
                        iq_val = iq_val + 32'h1;
                    end
                    tb_gateway.cpri_line_valid_drv = 1'b1;
                    tb_gateway.cpri_line_data_drv  = word_out;
                    end
                end
            end
            @(posedge cpri_clk);
            tb_gateway.cpri_line_valid_drv = 1'b0;
            end_iq = iq_val;
        end
    endtask

    //==================================================================
    // RX 任务：采 N 个 HF 的 cpri_tx 输出，校验每个 BF 的控制字 + 15 IQ。
    // IQ 期望从 exp_start 起，每字 +1。nibble 期望从 exp_nib 起。
    //==================================================================
    task rx_check;
        input  [15:0] num_hf;
        input  [31:0] exp_start_iq;
        input  [3:0]  exp_start_nib;
        output reg    pass;
        integer hf, bf, w;
        reg [31:0] exp_iq;
        reg [3:0]  exp_nib;
        reg [31:0] got;
        reg [3:0]  got_nib;
        begin
            pass   = 1'b1;
            exp_iq = exp_start_iq;
            exp_nib = exp_start_nib;
            for (hf = 0; hf < num_hf; hf = hf + 1) begin
                for (bf = 0; bf < 256; bf = bf + 1) begin
                    for (w = 0; w < 16; w = w + 1) begin
                        // 等 cpri_tx line_valid
                        do @(posedge cpri_clk);
                        while (tb_gateway.cpri_tx_line_valid_out === 1'b0);
                        got = tb_gateway.cpri_tx_line_data_out;
                        if (w == 0) begin
                            got_nib = got[3:0];
                            if (got_nib !== exp_nib) begin
                                $display("  [RX-FAIL] HF=%0d BF=%0d ctrl nibble: got %h exp %h",
                                         hf, bf, got_nib, exp_nib);
                                pass = 1'b0;
                            end
                            exp_nib = exp_nib + 4'h1;
                        end else begin
                            if (got !== exp_iq) begin
                                $display("  [RX-FAIL] HF=%0d BF=%0d w=%0d IQ: got %h exp %h",
                                         hf, bf, w, got, exp_iq);
                                pass = 1'b0;
                            end
                            exp_iq = exp_iq + 32'h1;
                        end
                    end
                end
            end
        end
    endtask

endmodule
