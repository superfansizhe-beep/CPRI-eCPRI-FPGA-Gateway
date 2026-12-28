//============================================================================
// ecpri_rx.v
//----------------------------------------------------------------------------
// eCPRI 接收（解封装侧）。从以太网 byte-stream 接收 eCPRI U-plane 包，校验
// 通用头（版本/MsgType），提取 IQ 载荷，按 32bit 大端拼回 IQ 字，配合 CPRI TX
// 的 iq_req 节奏输出 15 个 IQ 字。
//
// 接口说明：
//   输入 rx_* 是以太网来的 byte-stream（sop/eop/valid）。
//   输出 iq_word_valid/iq_word 是给 cpri_tx 的 IQ 字流。
//   本 demo 让 ecpri_rx 把整个包缓存后，由 cpri_tx 的 iq_req 触发逐字输出，
//   简化握手（小包 65B，缓存 15 字 RAM 足够）。
//============================================================================
module ecpri_rx (
    input  wire        eth_clk,
    input  wire        eth_rst_n,

    // 以太网 byte-stream 输入
    input  wire        rx_sop,
    input  wire        rx_eop,
    input  wire        rx_valid,
    input  wire [7:0]  rx_data,

    // 输出：解出的 IQ 字（按 cpri_tx 的 iq_req 节奏输出）
    input  wire        iq_req,         // 来自 cpri_tx（eth_clk 域已同步）
    output reg         iq_word_valid,
    output reg  [31:0] iq_word,

    // 状态/校验输出（给 TB 监视用）
    output reg         pkg_done,       // 一包解完拉 1 拍
    output reg         pkg_err         // 头校验失败
);

    localparam IQ_PER_BF = 15;

    // 解析状态机
    localparam S_WAIT  = 2'd0,    // 等 SOP
               S_HDR   = 2'd1,    // 收通用头
               S_SEQ   = 2'd2,    // 收 seq 子头
               S_PAY   = 2'd3;    // 收 IQ 载荷
    reg [1:0] state;

    reg [2:0] hdr_idx;            // 通用头字节序号 0..3
    reg [1:0] pay_byte_idx;       // 当前 IQ 字的字节偏移 0..3
    reg [4:0] iq_cnt;             // 已收 IQ 字数 0..14
    reg [31:0] iq_word_acc;       // 拼字节累加器
    reg [7:0]  seq_id_rx;

    // 缓存：15 个 IQ 字的小 RAM
    reg [31:0] iq_ram [0:IQ_PER_BF-1];
    reg [4:0] rd_idx;             // iq_req 触发的读指针 0..14
    reg       have_packet;        // 是否已缓存好一个完整包

    always @(posedge eth_clk or negedge eth_rst_n) begin
        if (!eth_rst_n) begin
            state        <= S_WAIT;
            hdr_idx      <= 3'd0;
            pay_byte_idx <= 2'd0;
            iq_cnt       <= 5'd0;
            iq_word_acc  <= 32'd0;
            seq_id_rx    <= 8'd0;
            pkg_done     <= 1'b0;
            pkg_err      <= 1'b0;
            have_packet  <= 1'b0;
            rd_idx       <= 5'd0;
            iq_word_valid<= 1'b0;
            iq_word      <= 32'd0;
        end else begin
            pkg_done <= 1'b0;

            //------------------------------------------------------------
            // 解析通路
            //------------------------------------------------------------
            case (state)
                S_WAIT: begin
                    if (rx_valid && rx_sop) begin
                        state   <= S_HDR;
                        hdr_idx <= 3'd0;
                        // 第一个字节就是 Octet1
                        if (rx_data != 8'h10) begin   // 版本错
                            pkg_err <= 1'b1;
                            state   <= S_WAIT;
                        end
                    end
                end

                S_HDR: begin
                    if (rx_valid) begin
                        case (hdr_idx)
                            // Octet1 已在 S_WAIT 处理过，这里从 Octet2 起
                            // 注：S_WAIT 已消费 Octet1，所以 hdr_idx=0 对应 Octet2
                            3'd0: begin
                                if (rx_data[3:0] != 4'h2) begin  // MsgType != U-plane
                                    pkg_err <= 1'b1;
                                    state   <= S_WAIT;
                                end
                            end
                            // Octet3/4 = PayloadSize，demo 不强校验大小，只跳过
                            default: ;
                        endcase
                        if (hdr_idx == 3'd2) begin
                            state <= S_SEQ;
                        end else begin
                            hdr_idx <= hdr_idx + 3'd1;
                        end
                    end
                    if (rx_eop) begin
                        // 异常：头没收完就 EOP
                        pkg_err <= 1'b1;
                        state   <= S_WAIT;
                    end
                end

                S_SEQ: begin
                    if (rx_valid) begin
                        seq_id_rx <= rx_data;     // 收 seq 子头
                        state      <= S_PAY;
                        pay_byte_idx <= 2'd0;
                        iq_cnt      <= 5'd0;
                    end
                end

                S_PAY: begin
                    if (rx_valid) begin
                        // 大端拼字节
                        case (pay_byte_idx)
                            2'd0: iq_word_acc[31:24] <= rx_data;
                            2'd1: iq_word_acc[23:16] <= rx_data;
                            2'd2: iq_word_acc[15:8]  <= rx_data;
                            2'd3: begin
                                iq_word_acc[7:0] <= rx_data;
                                // 一个 IQ 字拼完，写 RAM
                                iq_ram[iq_cnt] <= {iq_word_acc[31:24],
                                                   iq_word_acc[23:16],
                                                   iq_word_acc[15:8],
                                                   rx_data};
                                if (iq_cnt == IQ_PER_BF - 1) begin
                                    // 整包收完
                                    pkg_done    <= 1'b1;
                                    have_packet <= 1'b1;
                                    rd_idx      <= 5'd0;
                                    state       <= S_WAIT;
                                end else begin
                                    iq_cnt <= iq_cnt + 5'd1;
                                end
                                pay_byte_idx <= 2'd0;
                            end
                        endcase
                        if (pay_byte_idx != 2'd3)
                            pay_byte_idx <= pay_byte_idx + 2'd1;
                    end
                end

                default: state <= S_WAIT;
            endcase

            //------------------------------------------------------------
            // 输出通路：整包解完后，连续 15 拍把 RAM 里的字输出（每拍 1 字）
            // 这样可直接驱动 eth->cpri FIFO 的写使能，无需跨域握手。
            //------------------------------------------------------------
            iq_word_valid <= 1'b0;
            if (have_packet) begin
                iq_word       <= iq_ram[rd_idx];
                iq_word_valid <= 1'b1;
                if (rd_idx == IQ_PER_BF - 1) begin
                    have_packet <= 1'b0;   // 15 个字给完，等下一包
                end else begin
                    rd_idx <= rd_idx + 5'd1;
                end
            end
        end
    end

endmodule
