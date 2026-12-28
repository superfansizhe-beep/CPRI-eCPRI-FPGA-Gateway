//============================================================================
// cdc_fifo_async.v
//----------------------------------------------------------------------------
// 双时钟异步 FIFO（Gray 指针 + 两 DFF 同步器）。两个异步时钟域之间安全
// 传递数据的工业标准做法，也是本网关「CPRI 域 ↔ Ethernet 域」跨时钟域
// 传递 IQ/包字节的核心工程点。
//
// 设计要点（移植到紫光同创 PDS 时务必保持）：
//   1. 读写指针转 Gray 码后再跨域同步，避免多 bit 翻转被采到中间值。
//   2. 跨域同步用两级 DFF（打两拍），消除亚稳态。
//   3. 容量用 2^ADDR_W，深度比较位 = ADDR_W（不是 ADDR_W+1）。
//   4. 综合时这些同步寄存器要标 async_reg / set_false_path（见 doc）。
//
// 参数：
//   DATA_W : 数据位宽（CPRI→eth 路径传 32bit IQ 字；eth→CPRI 路径传字节）
//   ADDR_W : 地址位宽，深度 = 2^ADDR_W
//============================================================================
module cdc_fifo_async #(
    parameter DATA_W = 32,
    parameter ADDR_W = 6        // 深度 64
) (
    // 写侧（写时钟域 wr_clk）
    input  wire              wr_clk,
    input  wire              wr_rst_n,
    input  wire              wr_en,
    input  wire [DATA_W-1:0] wr_data,
    output wire              wr_full,

    // 读侧（读时钟域 rd_clk）
    input  wire              rd_clk,
    input  wire              rd_rst_n,
    input  wire              rd_en,
    output wire [DATA_W-1:0] rd_data,
    output wire              rd_empty
);

    localparam DEPTH = (1 << ADDR_W);

    // 存储体：用简单双口 RAM 行为建模，综合器会推断为 BRAM/分布式 RAM。
    reg [DATA_W-1:0] mem [0:DEPTH-1];

    //------------------------------------------------------------------------
    // 写指针（二进制 + Gray），写时钟域
    //------------------------------------------------------------------------
    reg  [ADDR_W:0] wr_ptr_bin, wr_ptr_gray;
    wire [ADDR_W:0] wr_ptr_bin_next  = wr_ptr_bin  + (wr_en & !wr_full);
    wire [ADDR_W:0] wr_ptr_gray_next = wr_ptr_bin_next ^ (wr_ptr_bin_next >> 1);

    always @(posedge wr_clk or negedge wr_rst_n) begin
        if (!wr_rst_n) begin
            wr_ptr_bin  <= {(ADDR_W+1){1'b0}};
            wr_ptr_gray <= {(ADDR_W+1){1'b0}};
        end else begin
            wr_ptr_bin  <= wr_ptr_bin_next;
            wr_ptr_gray <= wr_ptr_gray_next;
        end
    end

    // 写入存储体
    always @(posedge wr_clk) begin
        if (wr_en & !wr_full)
            mem[wr_ptr_bin[ADDR_W-1:0]] <= wr_data;
    end

    //------------------------------------------------------------------------
    // 读指针（二进制 + Gray），读时钟域
    //   提前声明：写时钟域的同步器需要引用 rd_ptr_gray
    //------------------------------------------------------------------------
    reg  [ADDR_W:0] rd_ptr_bin, rd_ptr_gray;
    wire [ADDR_W:0] rd_ptr_bin_next  = rd_ptr_bin  + (rd_en & !rd_empty);
    wire [ADDR_W:0] rd_ptr_gray_next = rd_ptr_bin_next ^ (rd_ptr_bin_next >> 1);

    // 同步读指针到写时钟域（两级 DFF）
    reg  [ADDR_W:0] rd_ptr_gray_sync1, rd_ptr_gray_sync2;
    always @(posedge wr_clk or negedge wr_rst_n) begin
        if (!wr_rst_n) begin
            rd_ptr_gray_sync1 <= {(ADDR_W+1){1'b0}};
            rd_ptr_gray_sync2 <= {(ADDR_W+1){1'b0}};
        end else begin
            rd_ptr_gray_sync1 <= rd_ptr_gray;   // 来自读时钟域
            rd_ptr_gray_sync2 <= rd_ptr_gray_sync1;
        end
    end

    // 满 = 写指针(当前) 与 同步过来的读指针，最高两位相反、其余相同。
    //   注意：必须用寄存后的 wr_ptr_gray，不能用 wr_ptr_gray_next——
    //   否则会和 wr_ptr_bin_next (= wr_ptr_bin + !wr_full) 形成组合反馈环，
    //   导致仿真零时间死循环。用寄存值会"保守判满"（晚一拍），但安全。
    assign wr_full = (wr_ptr_gray == ({~rd_ptr_gray_sync2[ADDR_W:ADDR_W-1],
                                        rd_ptr_gray_sync2[ADDR_W-2:0]}));

    always @(posedge rd_clk or negedge rd_rst_n) begin
        if (!rd_rst_n) begin
            rd_ptr_bin  <= {(ADDR_W+1){1'b0}};
            rd_ptr_gray <= {(ADDR_W+1){1'b0}};
        end else begin
            rd_ptr_bin  <= rd_ptr_bin_next;
            rd_ptr_gray <= rd_ptr_gray_next;
        end
    end

    // 同步写指针到读时钟域（两级 DFF）
    reg  [ADDR_W:0] wr_ptr_gray_sync1, wr_ptr_gray_sync2;
    always @(posedge rd_clk or negedge rd_rst_n) begin
        if (!rd_rst_n) begin
            wr_ptr_gray_sync1 <= {(ADDR_W+1){1'b0}};
            wr_ptr_gray_sync2 <= {(ADDR_W+1){1'b0}};
        end else begin
            wr_ptr_gray_sync1 <= wr_ptr_gray;   // 来自写时钟域
            wr_ptr_gray_sync2 <= wr_ptr_gray_sync1;
        end
    end

    // 空 = 两个 Gray 指针完全相等
    assign rd_empty = (rd_ptr_gray == wr_ptr_gray_sync2);

    // 读数据（读指针 bin 计算出来的地址，读使能时指针前移）
    assign rd_data = mem[rd_ptr_bin[ADDR_W-1:0]];

endmodule
