//============================================================================
// ecpri_tx.v
//----------------------------------------------------------------------------
// eCPRI 发送（封装侧）。把 CPRI 解出的每个基本帧的 IQ 载荷封装成
// 一个 eCPRI U-plane 包，从以太网侧 byte-stream 接口发出。
//
// eCPRI 包格式（eCPRI v1.2 通用头 + U-plane 子头，demo 简化，详见 doc）：
//   Octet 1 : Version(4)=0x1 + reserved => 0x10
//   Octet 2 : MsgType(4)=0x2 (U-plane)  => 0x02
//   Octet 3 : PayloadSize[15:8]         => 0x00
//   Octet 4 : PayloadSize[7:0]          => 0x3D (61)
//   Octet 5 : U-plane 子头 seq_id[7:0]
//   Octet 6..65 : IQ 载荷（15 字 × 4B = 60B）
//   整包 65 字节。
//
// 设计（读/发解耦，稳健易验证）：
//   阶段1 S_LOAD：从 FIFO 连续读 15 个 IQ 字，存进本地 reg 文件 iq_buf[0..14]。
//                 每拍读 1 个（fifo_rd_en=1），15 拍读完。
//   阶段2 S_SEND：按字节顺序发送整包：5 字节头 + 15×4 字节 IQ（从 iq_buf 取）。
//   这样 FIFO 读和字节发送完全分开，不存在预读/错位问题。
//============================================================================
module ecpri_tx (
    input  wire        eth_clk,
    input  wire        eth_rst_n,

    input  wire        iq_word_valid,  // FIFO 非空即有 IQ
    input  wire [31:0] iq_word,        // FIFO 读出的当前 IQ 字
    input  wire        bf_strobe,      // 新 BF（本设计不强依赖，保留接口）

    output wire        fifo_rd_en,

    output reg         tx_sop,
    output reg         tx_eop,
    output reg         tx_valid,
    output reg  [7:0]  tx_data
);

    localparam IQ_PER_BF    = 15;
    localparam IQ_BYTE_LEN  = IQ_PER_BF * 4;          // 60
    localparam PAYLOAD_SIZE = IQ_BYTE_LEN + 1;        // 61 = 0x003D
    localparam TOTAL_BYTES  = 5 + IQ_BYTE_LEN;        // 65

    localparam S_IDLE = 2'd0,
               S_LOAD = 2'd1,   // 从 FIFO 读 15 个字到本地
               S_SEND = 2'd2,   // 发送整包
               S_DONE = 2'd3;
    reg [1:0]  state;

    // 本地 IQ 缓存
    reg [31:0] iq_buf [0:IQ_PER_BF-1];
    reg [4:0]  load_idx;        // S_LOAD 时写 iq_buf 的索引 0..14
    reg [6:0]  send_idx;        // S_SEND 时已发字节数 0..64
    reg [7:0]  seq_id;

    // S_SEND 时根据 send_idx 取字节
    //   send_idx 0..4  : 头/seq
    //   send_idx 5..64 : IQ，字序号 = (send_idx-5)/4，字节 = (send_idx-5)%4
    wire [6:0] iq_offset  = send_idx - 7'd5;             // 0..59
    wire [5:0] iq_word_idx = iq_offset[6:2];             // /4 => 0..14
    wire [1:0] iq_byte_off = iq_offset[1:0];             // %4 => 0..3
    reg  [31:0] iq_word_sel;

    // fifo_rd_en：组合输出，避免寄存器延迟导致首字错位。
    //   在 S_LOAD 且 FIFO 非空时拉高；读够 15 个后由 load_idx 停止。
    assign fifo_rd_en = (state == S_LOAD) && iq_word_valid && (load_idx < IQ_PER_BF);

    function [7:0] hdr_byte;
        input [6:0] idx;
        begin
            case (idx)
                7'd0: hdr_byte = 8'h10;
                7'd1: hdr_byte = 8'h02;
                7'd2: hdr_byte = 8'h00;
                7'd3: hdr_byte = PAYLOAD_SIZE[7:0];
                7'd4: hdr_byte = seq_id;
                default: hdr_byte = 8'h00;
            endcase
        end
    endfunction

    integer k;
    always @(posedge eth_clk or negedge eth_rst_n) begin
        if (!eth_rst_n) begin
            state     <= S_IDLE;
            load_idx  <= 5'd0;
            send_idx  <= 7'd0;
            seq_id    <= 8'd0;
            tx_sop    <= 1'b0;
            tx_eop    <= 1'b0;
            tx_valid  <= 1'b0;
            tx_data   <= 8'h00;
            for (k=0;k<IQ_PER_BF;k=k+1) iq_buf[k] <= 32'd0;
        end else begin
            tx_sop     <= 1'b0;
            tx_eop     <= 1'b0;
            tx_valid   <= 1'b0;

            case (state)
                //----------------------------------------------------------
                S_IDLE: begin
                    // 等 bf_strobe：标志一个 BF 的 15 个 IQ 字已全部进 FIFO，
                    // 可安全连续读取，不会读空。
                    if (bf_strobe) begin
                        state    <= S_LOAD;
                        load_idx <= 5'd0;
                    end
                end

                //----------------------------------------------------------
                // 从 FIFO 连续读 15 个字（fifo_rd_en 已由组合逻辑驱动）
                S_LOAD: begin
                    if (iq_word_valid) begin
                        iq_buf[load_idx]<= iq_word;     // 组合读：本拍 iq_word 即当前字
                        if (load_idx == IQ_PER_BF - 1) begin
                            state    <= S_SEND;
                            send_idx <= 7'd0;
                        end else begin
                            load_idx <= load_idx + 5'd1;
                        end
                    end
                    // FIFO 空则原地等（保持 load_idx）
                end

                //----------------------------------------------------------
                // 发送整包 65 字节
                S_SEND: begin
                    tx_valid <= 1'b1;
                    if (send_idx < 7'd5) begin
                        tx_data <= hdr_byte(send_idx);
                        if (send_idx == 7'd0) tx_sop <= 1'b1;
                    end else begin
                        // 从 iq_buf 取字节（大端）
                        iq_word_sel = iq_buf[iq_word_idx];
                        case (iq_byte_off)
                            2'd0: tx_data <= iq_word_sel[31:24];
                            2'd1: tx_data <= iq_word_sel[23:16];
                            2'd2: tx_data <= iq_word_sel[15:8];
                            2'd3: tx_data <= iq_word_sel[7:0];
                        endcase
                    end

                    if (send_idx == TOTAL_BYTES - 1) begin
                        tx_eop <= 1'b1;
                        state  <= S_DONE;
                    end else begin
                        send_idx <= send_idx + 7'd1;
                    end
                end

                //----------------------------------------------------------
                S_DONE: begin
                    seq_id <= seq_id + 8'd1;
                    state  <= S_IDLE;
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
