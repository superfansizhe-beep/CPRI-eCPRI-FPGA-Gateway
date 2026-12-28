//============================================================================
// cpri_tx.v
//----------------------------------------------------------------------------
// CPRI 发送（成帧侧）。按 BF 节奏生成 16 个字：word0 控制字 + word1..15
// 装载来自 FIFO（eth→cpri 方向解出来的 IQ）的 15 个 IQ 字。
//
// 工作方式：内部 word_cnt 0..15 自跑，word0 时输出控制字(控制 nibble 可配
// /回环自增)，word1..15 时从输入 iq 流(已对齐)取 15 个字填入。
// 本 demo 用「请求-应答」握手：word1..15 期间拉 iq_req，外部 IQ 源在每个
// iq_req 拍提供 iq_word，本模块原样装载。
//============================================================================
module cpri_tx (
    input  wire        cpri_clk,
    input  wire        cpri_rst_n,

    // 成帧后线侧输出（与 cpri_rx 线侧接口对称）
    output reg         line_valid,
    output reg  [31:0] line_data,

    // IQ 输入（从 eth→cpri FIFO 取出的 15 个 IQ 字）
    output reg         iq_req,         // 需要 IQ 字时拉高（word1..15 各 1 拍）
    input  wire [31:0] iq_word,        // 外部提供的 IQ 字

    // 控制（控制字低 4 位 nibble）
    input  wire [3:0]  ctrl_nibble_in  // 外部设定的控制 nibble（可来自对端 rx）
);

    reg [4:0] word_cnt;        // 0..15
    reg [8:0] bf_cnt;
    reg [7:0] hf_num;

    always @(posedge cpri_clk or negedge cpri_rst_n) begin
        if (!cpri_rst_n) begin
            word_cnt   <= 5'd0;
            bf_cnt     <= 9'd0;
            hf_num     <= 8'd0;
            line_valid <= 1'b0;
            line_data  <= 32'd0;
            iq_req     <= 1'b0;
        end else begin
            line_valid <= 1'b1;        // CPRI 线侧常发，保持 BF 节奏
            iq_req     <= 1'b0;

            if (word_cnt == 5'd0) begin
                // 控制字 word0：[3:0]=nibble, [4]=0(hf/bf mark, demo 不细做)
                line_data <= {27'd0, ctrl_nibble_in};
                if (bf_cnt == 9'd255) begin
                    bf_cnt <= 9'd0;
                    hf_num <= hf_num + 8'd1;
                end else
                    bf_cnt <= bf_cnt + 9'd1;
            end else begin
                // IQ 用户面字 word1..15：从 iq 流装载
                line_data <= iq_word;
                iq_req    <= 1'b1;
            end

            if (word_cnt == 5'd15)
                word_cnt <= 5'd0;
            else
                word_cnt <= word_cnt + 5'd1;
        end
    end

endmodule
