//============================================================================
// cpri_rx.v
//----------------------------------------------------------------------------
// CPRI 接收（解帧侧）。输入是 CPRI 线侧「已字对齐」的并行字流（SERDES
// 在真实 FPGA 里是 GTH/GTP 硬核，本 demo 不模拟 PCS/对齐，直接给 32bit 字）。
// 输出：每个基本帧(BF)提取出 1 个控制字 + 15 个 IQ 用户面字，打一拍同步输出。
//
// CPRI 基本帧结构（本 demo 建模，详见 doc/protocol_notes.md）：
//   1 BF = 16 个字
//     word0  = 控制字 (本 demo: [3:0]=ctrl_nibble, [4]=hf_bf_mark)
//     word1..15 = IQ 用户面数据 (15 个 32bit 字)
//   超帧(SF) = 4 BF；超超帧(HF) = 256 BF ≈ 66.67us
//
// 同步机制（demo 级）：本 demo 假设线侧已同步（真实 CPRI 用 K28.5 对齐字 +
// 状态机做 line bit sync / HFN sync）。这里用一个计 word 数的状态机直接
// 锁定 BF 边界。TB 的 CPRI BFM 也用同一套计数器，所以天然对齐。
//============================================================================
module cpri_rx (
    input  wire        cpri_clk,
    input  wire        cpri_rst_n,

    // CPRI 线侧（已对齐的并行字流）
    input  wire        line_valid,     // 线侧数据有效（常为 1，保持 BF 节奏）
    input  wire [31:0] line_data,      // 当前 32bit 字

    // 提取出的基本帧输出（每个 BF 输出一次，跟 15 个 IQ 一起逐字出）
    output reg         bf_strobe,      // BF 第 0 个字(控制字)出现的拍，高 1 拍
    output reg         iq_word_valid,  // IQ 用户面字有效（每 BF 拉高 15 拍）
    output reg  [31:0] iq_word,        // 当前 IQ 用户面字
    output reg  [3:0]  ctrl_nibble,    // 控制字低 4 位（C&M 慢速子通道 nibble）
    output reg  [7:0]  hf_num,         // 超超帧号（0..255，每个 HF 边界 +1）
    output reg         bf_done         // 一个 BF 的 15 个 IQ 字全部输出完，拉 1 拍
);

    // word 计数器：0..15 标记 BF 内位置
    reg [4:0] word_cnt;        // 0..15 用 4 bit 够，多 1 bit 便于调试
    reg [8:0] bf_cnt;          // 0..255 标记 HF 内 BF 号

    wire is_control_word = (word_cnt == 5'd0);

    always @(posedge cpri_clk or negedge cpri_rst_n) begin
        if (!cpri_rst_n) begin
            word_cnt     <= 5'd0;
            bf_cnt       <= 9'd0;
            hf_num       <= 8'd0;
            bf_strobe    <= 1'b0;
            iq_word_valid<= 1'b0;
            iq_word      <= 32'd0;
            ctrl_nibble  <= 4'd0;
            bf_done      <= 1'b0;
        end else begin
            //------------------------------------------------------------
            // 默认值（每拍清零，line_valid=0 时也保持输出无效，避免
            // iq_word_valid 残留为 1 导致 FIFO 被持续写入陈旧数据）
            //------------------------------------------------------------
            bf_strobe     <= 1'b0;
            iq_word_valid <= 1'b0;
            bf_done       <= 1'b0;

            if (line_valid) begin
            //------------------------------------------------------------
            // 命中控制字(word0)：锁存控制字段，拉 bf_strobe
            //------------------------------------------------------------
            if (is_control_word) begin
                bf_strobe    <= 1'b1;
                ctrl_nibble  <= line_data[3:0];
                // 每进一个新 BF，BF 计数 +1；到 256 进位到 HF
                if (bf_cnt == 9'd255) begin
                    bf_cnt <= 9'd0;
                    hf_num <= hf_num + 8'd1;
                end else begin
                    bf_cnt <= bf_cnt + 9'd1;
                end
            end else begin
                //--------------------------------------------------------
                // IQ 用户面字(word1..15)直通
                //--------------------------------------------------------
                iq_word_valid <= 1'b1;
                iq_word       <= line_data;
                // word15 是本 BF 最后一个 IQ 字：输出它之后整个 BF 完成
                if (word_cnt == 5'd15)
                    bf_done <= 1'b1;
            end

            //------------------------------------------------------------
            // word 计数推进：0..15 循环
            //------------------------------------------------------------
            if (word_cnt == 5'd15)
                word_cnt <= 5'd0;
            else
                word_cnt <= word_cnt + 5'd1;
            end // if (line_valid)
        end // else (rst)
    end

endmodule
