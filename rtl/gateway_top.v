//============================================================================
// gateway_top.v
//----------------------------------------------------------------------------
// 5G 前传 CPRI<->eCPRI 双向适配网关顶层。
//
// 两条链路通过两个异步 FIFO 跨时钟域互联：
//
//   cpri_clk 域                                   eth_clk 域
//  ----------    FIFO(cdc_iq)     -------------
//  | cpri_rx | ----------------> | ecpri_tx  |  -> eth byte-stream (c2e_*)
//  ----------    (32bit IQ 字)    -------------
//                                ^
//  ----------    FIFO(cdc_iq)     -------------
//  | cpri_tx | <---------------- | ecpri_rx  |  <- eth byte-stream (e2c_*)
//  ----------    (32bit IQ 字)    -------------
//
// 设计说明（demo 级简化，移植要点见 doc/protocol_notes.md）：
//   1. 单 bit 控制信号(bf_strobe)跨域用两级 DFF 同步。BF 节奏 ~us 级，
//      eth 时钟 ~6.4ns，采样余量充足。
//   2. 多 bit 数据(IQ 字)走 Gray 指针异步 FIFO（cdc_fifo_async）。
//   3. 复位：异步复位 + 各自时钟域同步释放。
//============================================================================
module gateway_top (
    // 时钟/复位
    input wire cpri_clk,
    input wire eth_clk,
    input wire rst_n,           // 异步复位

    // ---- CPRI 线侧（RX 方向：从线进） ----
    input  wire        cpri_line_valid,
    input  wire [31:0] cpri_line_data,

    // ---- CPRI 线侧（TX 方向：发到线） ----
    output wire        cpri_tx_line_valid,
    output wire [31:0] cpri_tx_line_data,

    // ---- 以太网 byte-stream：CPRI->eCPRI 方向（出口） ----
    output wire        c2e_tx_sop,
    output wire        c2e_tx_eop,
    output wire        c2e_tx_valid,
    output wire [7:0]  c2e_tx_data,

    // ---- 以太网 byte-stream：eCPRI->CPRI 方向（入口） ----
    input  wire        e2c_rx_sop,
    input  wire        e2c_rx_eop,
    input  wire        e2c_rx_valid,
    input  wire [7:0]  e2c_rx_data,

    // 控制：cpri_tx 控制字 nibble（demo 从外部/回灌）
    input  wire [3:0]  cpri_tx_ctrl_nibble
);

    //--------------------------------------------------------------------
    // 复位分发：两域各自同步释放（异步复位、同步释放，防亚稳态）
    //--------------------------------------------------------------------
    reg cpri_rst_n_sync1, cpri_rst_n_sync2;
    reg eth_rst_n_sync1,  eth_rst_n_sync2;
    always @(posedge cpri_clk) begin
        cpri_rst_n_sync1 <= rst_n;
        cpri_rst_n_sync2 <= cpri_rst_n_sync1;
    end
    always @(posedge eth_clk) begin
        eth_rst_n_sync1  <= rst_n;
        eth_rst_n_sync2  <= eth_rst_n_sync1;
    end
    wire cpri_rst_n = cpri_rst_n_sync2;
    wire eth_rst_n  = eth_rst_n_sync2;

    //--------------------------------------------------------------------
    // CPRI RX：解帧（cpri_clk 域）
    //--------------------------------------------------------------------
    wire        bf_strobe_c;       // cpri_clk 域，BF word0 拍
    wire        iq_word_valid_c;   // cpri_clk 域，IQ 字有效
    wire [31:0] iq_word_c;
    wire [3:0]  ctrl_nibble_c;
    wire [7:0]  hf_num_c;
    wire        bf_done_c;         // cpri_clk 域，一个 BF 的 15 字写完

    cpri_rx u_cpri_rx (
        .cpri_clk       (cpri_clk),
        .cpri_rst_n     (cpri_rst_n),
        .line_valid     (cpri_line_valid),
        .line_data      (cpri_line_data),
        .bf_strobe      (bf_strobe_c),
        .iq_word_valid  (iq_word_valid_c),
        .iq_word        (iq_word_c),
        .ctrl_nibble    (ctrl_nibble_c),
        .hf_num         (hf_num_c),
        .bf_done        (bf_done_c)
    );

    //====================================================================
    // 方向 1：CPRI -> eCPRI
    //====================================================================
    // CPRI 域每个 BF 产生 15 个 iq_word_valid(每拍 1 个 IQ 字)，写入 FIFO。
    // ETH 域 ecpri_tx 在 bf_strobe 触发后，从 FIFO 逐字读出 15 个 IQ 字封包。
    //
    // FIFO 读控制：让 ecpri_tx 用内部状态机驱动 rd_en（S_IQ 状态每字读 4 次，
    // 对应 4 个字节）。rd_data 在 rd_en 后当拍有效（同步读 FIFO 本设计是
    // 组合读，rd_en 拉高当拍数据即出现在 rd_data）。

    wire        fifo_c2e_full;
    wire [31:0] fifo_c2e_rd_data;
    wire        fifo_c2e_empty;
    wire        fifo_c2e_rd_en;

    cdc_fifo_async #(.DATA_W(32), .ADDR_W(5)) u_fifo_c2e (
        .wr_clk   (cpri_clk),
        .wr_rst_n (cpri_rst_n),
        .wr_en    (iq_word_valid_c),
        .wr_data  (iq_word_c),
        .wr_full  (fifo_c2e_full),
        .rd_clk   (eth_clk),
        .rd_rst_n (eth_rst_n),
        .rd_en    (fifo_c2e_rd_en),
        .rd_data  (fifo_c2e_rd_data),
        .rd_empty (fifo_c2e_empty)
    );

    // bf_done 跨域：cpri_clk -> eth_clk（两级同步）
    //   bf_done 标志"一个 BF 的 15 个 IQ 字已全部写入 FIFO"，eth 域收到后
    //   即可安全地开始读 15 个字封包。单 bit 脉冲，BF 节奏 ~us 级，
    //   eth 时钟 ~6.4ns，两级同步采样余量充足。
    reg bf_done_eth_s1, bf_done_eth_s2;
    always @(posedge eth_clk) begin
        bf_done_eth_s1 <= bf_done_c;
        bf_done_eth_s2 <= bf_done_eth_s1;
    end

    ecpri_tx u_ecpri_tx (
        .eth_clk       (eth_clk),
        .eth_rst_n     (eth_rst_n),
        .iq_word_valid (!fifo_c2e_empty),       // FIFO 有数据即视为 IQ 可用
        .iq_word       (fifo_c2e_rd_data),
        .bf_strobe     (bf_done_eth_s2),        // BF 数据就绪（15 字已写完）
        .fifo_rd_en    (fifo_c2e_rd_en),
        .tx_sop        (c2e_tx_sop),
        .tx_eop        (c2e_tx_eop),
        .tx_valid      (c2e_tx_valid),
        .tx_data       (c2e_tx_data)
    );

    //====================================================================
    // 方向 2：eCPRI -> CPRI
    //====================================================================
    // ecpri_rx 解出的 IQ 字写入 FIFO；cpri_tx 在 word1..15 节奏读出 15 字。

    wire        e2c_iq_word_valid;
    wire [31:0] e2c_iq_word;
    wire        cpri_tx_iq_req;

    ecpri_rx u_ecpri_rx (
        .eth_clk       (eth_clk),
        .eth_rst_n     (eth_rst_n),
        .rx_sop        (e2c_rx_sop),
        .rx_eop        (e2c_rx_eop),
        .rx_valid      (e2c_rx_valid),
        .rx_data       (e2c_rx_data),
        .iq_req        (1'b0),                  // eth 域不需 req，解出即写 FIFO
        .iq_word_valid (e2c_iq_word_valid),
        .iq_word       (e2c_iq_word),
        .pkg_done      (),
        .pkg_err       ()
    );

    wire        fifo_e2c_full;
    wire [31:0] fifo_e2c_rd_data;
    wire        fifo_e2c_empty;

    cdc_fifo_async #(.DATA_W(32), .ADDR_W(5)) u_fifo_e2c (
        .wr_clk   (eth_clk),
        .wr_rst_n (eth_rst_n),
        .wr_en    (e2c_iq_word_valid),
        .wr_data  (e2c_iq_word),
        .wr_full  (fifo_e2c_full),
        .rd_clk   (cpri_clk),
        .rd_rst_n (cpri_rst_n),
        .rd_en    (cpri_tx_iq_req),
        .rd_data  (fifo_e2c_rd_data),
        .rd_empty (fifo_e2c_empty)
    );

    cpri_tx u_cpri_tx (
        .cpri_clk       (cpri_clk),
        .cpri_rst_n     (cpri_rst_n),
        .line_valid     (cpri_tx_line_valid),
        .line_data      (cpri_tx_line_data),
        .iq_req         (cpri_tx_iq_req),
        .iq_word        (fifo_e2c_rd_data),
        .ctrl_nibble_in (cpri_tx_ctrl_nibble)
    );

endmodule
