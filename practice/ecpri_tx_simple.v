//============================================================================
// ecpri_tx_simple.v  ——  你来写！
//----------------------------------------------------------------------------
// 任务：把 15 个 IQ 字（每个 32 位）封装成一个 eCPRI 包，逐字节发出去。
//
// 你要拼出来的包长这样（共 65 字节 = 5 头 + 60 载荷）：
//   字节0: 0x10  (版本号=1)
//   字节1: 0x02  (类型=U-plane)
//   字节2: 0x00  (长度高字节)
//   字节3: 0x3D  (长度低字节，十进制61)
//   字节4: seq   (序号，每发一个包 +1)
//   字节5..64: 15 个 IQ 字，每个拆成 4 字节，大端序（高位先发）
//
// 状态机（3 个状态）：
//   S_IDLE  : 等 bf_done（15个IQ都到齐的信号）
//   S_HDR   : 逐字节发头部 5 字节
//   S_IQ    : 逐字节发 IQ 载荷（15 字 × 4 字节 = 60 字节）
//============================================================================
module ecpri_tx_simple (
    input  wire        clk,
    input  wire        rst_n,

    input  wire        iq_valid,       // "有一个 IQ 字来了！"（从 FIFO 来）
    input  wire [31:0] iq_word,        // IQ 字内容（32位）
    input  wire        bf_done,        // "15个IQ都到齐了！"（开始封包的信号）

    output reg         tx_valid,       // "现在发出的字节有效！"
    output reg  [7:0]  tx_data,        // 发出的字节
    output reg         tx_sop,         // "包开始了！"（发字节0时拉高1拍）
    output reg         tx_eop          // "包结束了！"（发最后字节时拉高1拍）
);

    //==================================================================
    // 第 1 步：定义状态（3 个，我已经给你定义好了）
    //==================================================================
    localparam S_IDLE = 2'd0;     // 等开始
    localparam S_LOAD = 2'd1;     // 先存15个IQ字到数组
    localparam S_HDR  = 2'd2;     // 发头部
    localparam S_IQ   = 2'd3;     // 发 IQ

    reg [1:0]  state;              // 当前状态
    reg [2:0]  hdr_idx;            // 头部字节序号 0~4
    reg [6:0]  byte_idx;           // 整包字节序号 0~64（计数用）
    reg [1:0]  byte_in_word;       // 当前 IQ 字的第几个字节 0~3
    reg [3:0]  iq_idx;             // 当前是第几个 IQ 字 0~14
    reg [3:0]  load_idx;           // 存IQ字时的索引 0~14
    reg [7:0]  seq_id;             // 包序号
    reg [31:0] iq_buf [0:14];      // 存15个IQ字的数组

    //==================================================================
    // 头部 5 个字节的固定值（我给你写好了，直接用）
    //==================================================================
    // 用一个组合逻辑，根据 hdr_idx 选出对应的头字节
    reg [7:0] hdr_byte;
    always @(*) begin
        case (hdr_idx)
            3'd0: hdr_byte = 8'h10;     // 版本=1
            3'd1: hdr_byte = 8'h02;     // 类型=U-plane
            3'd2: hdr_byte = 8'h00;     // 长度高字节
            3'd3: hdr_byte = 8'h3D;     // 长度低字节
            3'd4: hdr_byte = seq_id;    // 序号
            default: hdr_byte = 8'h00;
        endcase
    end

    always @(posedge clk or negedge rst_n) begin
        if (rst_n == 1'b0) begin
            state <= S_IDLE;
            hdr_idx <= 3'd0;
            byte_idx <= 7'd0;
            byte_in_word <= 2'd0;
            iq_idx <= 4'd0;
            seq_id <= 8'd0;

            tx_valid <= 1'b0;
            tx_data <= 8'd0;
            tx_sop <= 1'b0;
            tx_eop <= 1'b0;
            state <= S_IDLE;
        end
        else begin
            tx_sop <=0;
            tx_eop <=0;
            tx_valid <=0;

            case (state)
                S_IDLE: begin
                    if (bf_done)begin
                        state <= S_LOAD;
                        load_idx <=0;
                        // bf_done 这一拍的 iq_word 就是第1个字，存进去
                        iq_buf[0] <= iq_word;
                        load_idx <= 4'd1;
                    end
                end
                S_LOAD: begin
                    // 把进来的 IQ 字存进数组
                    if (iq_valid) begin
                        iq_buf[load_idx] <= iq_word;
                        if (load_idx == 4'd14) begin
                            state <= S_HDR;
                            hdr_idx <=0;
                        end else begin
                            load_idx <= load_idx + 1;
                        end
                    end
                end
                S_HDR:begin
                    tx_data <= hdr_byte;
                    hdr_idx <= hdr_idx+1;
                    tx_valid <=1;
                    if (hdr_idx==0) tx_sop <=1;
                    if (hdr_idx==4)begin
                        state <= S_IQ;
                        iq_idx <=0;
                        byte_in_word <=0;
                    end
                end
                S_IQ:begin
                    tx_valid <=1;
                    // 从数组 iq_buf 取第 iq_idx 个字，拆4字节发
                    case (byte_in_word)
                        2'd0: tx_data <= iq_buf[iq_idx][31:24];
                        2'd1: tx_data <= iq_buf[iq_idx][23:16];
                        2'd2: tx_data <= iq_buf[iq_idx][15:8];
                        2'd3: tx_data <= iq_buf[iq_idx][7:0];
                    endcase
                    if (byte_in_word==3)begin
                        byte_in_word <=2'd0;
                        if (iq_idx ==4'd14)begin
                            tx_eop <= 1;
                            state <= S_IDLE;
                            seq_id <= seq_id +1;
                        end
                        else begin
                            iq_idx <= iq_idx +1;
                        end
                    end
                    else begin
                        byte_in_word <= byte_in_word + 1'b1;
                    end
                end
                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
