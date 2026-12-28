//============================================================================
// cpri_rx_simple.v  ——  你来写！
//----------------------------------------------------------------------------
// 任务：实现一个"最简版 cpri_rx"。
//
// 背景回顾（你已经懂的）：
//   传送带上一箱箱运来货物（每箱是 32bit 数字 line_data）。
//   每 16 箱是一组（一列火车）。规则：
//     第 0 箱：是控制信息 → 取低 4 位存进 ctrl_nibble，并喊"新组开始"(bf_strobe=1)
//     第 1~15 箱：是通话信号 → 存进 iq_word，并喊"这是信号"(iq_word_valid=1)
//
// 你要做的事（用 Python 思路想，用 Verilog 写）：
//   1. 维护一个计数器 word_cnt，记住"这是第几箱"
//   2. 每个时钟拍，根据 word_cnt 是 0 还是不是 0，做不同处理
//   3. word_cnt 数到 16 就清零
//============================================================================
module cpri_rx_simple (
    input  wire        clk,            // 时钟（你的工作节拍）
    input  wire        rst_n,          // 复位（=0 时归零）

    input  wire        line_valid,     // 传送带上有货吗？(1=有)
    input  wire [31:0] line_data,      // 进来的货（32bit）

    output reg         bf_strobe,      // "新组开始了！"（第0箱时拉高1拍）
    output reg [3:0]   ctrl_nibble,    // 第0箱的控制信息（低4位）
    output reg         iq_word_valid,  // "这是通话信号！"（第1~15箱时拉高）
    output reg [31:0]  iq_word,        // 通话信号内容
    output reg         bf_done          // "一组结束了！"（第15箱时拉高1拍）
);

    reg [3:0] word_cnt;// 第一步：定义你的计数器 word_cnt（提示：要数到 16，需要几位？）
    // 在这里写： reg [?:0] word_cnt;



    // 第二步：写 always @(posedge clk) 块
    //   思路（跟你那段 Python 一样）：
    //     if 复位(!rst_n) → 全部清零
    //    else if 有货(line_valid) →
    //       先把所有输出默认设成 0（重要！防止"编假货"bug）
    //       if word_cnt == 0：   ← 这是第0箱（控制信息）
    //         ctrl_nibble <= line_data 的低4位
    //         bf_strobe <= 1
    //       else：                ← 这是第1~15箱（通话信号）
    //         iq_word <= line_data
    //         iq_word_valid <= 1
    //       word_cnt 加1（满16就清0）
    //
    // 提示几个语法点：
    //   - 取低4位：line_data[3:0]
    //   - 赋值用 <=
    //   - "满16清零"：if (word_cnt == 15) word_cnt <= 0; else word_cnt <= word_cnt + 1;
    //
    // 在这里写你的 always 块：



    always @(posedge clk or negedge rst_n)begin
        if(!rst_n) begin
            word_cnt <= 4'b0;
            bf_strobe <= 1'b0;
            ctrl_nibble <=4'b0;
            iq_word_valid <=1'b0;
            iq_word <=32'b0;
            bf_done <= 1'b0;
        end
    
        else begin
            bf_strobe <=1'b0;
            ctrl_nibble <=4'b0;
            iq_word_valid <=1'b0;
            iq_word <=32'b0;
            bf_done <= 1'b0;

           if (line_valid)begin

                if (word_cnt == 4'b0) begin
                  bf_strobe <= 1'b1;
                  ctrl_nibble <= line_data[3:0];
                end
                else begin
                   iq_word<= line_data;
                   iq_word_valid <= 1'b1;
                end
        
                if (word_cnt== 4'b1111) begin
                    word_cnt <= 4'b0;
                    bf_done <= 1'b1;
                end
                else begin
                     word_cnt <= word_cnt+1;
                 end
            end
        end
    end
endmodule
