//============================================================================
// fifo_simple.v  ——  单时钟 FIFO（先进先出队列）
//============================================================================
module fifo_simple #(
    parameter DATA_W = 8,
    parameter ADDR_W = 3
) (
    input  wire             clk,
    input  wire             rst_n,

    input  wire             wr_en,
    input  wire [DATA_W-1:0] wr_data,

    input  wire             rd_en,

    output wire             empty,
    output wire             full,

    output wire [DATA_W-1:0] rd_data
);

    localparam DEPTH = (1 << ADDR_W);

    reg [DATA_W-1:0] mem [0:DEPTH-1];
    reg [ADDR_W:0]   wr_ptr;
    reg [ADDR_W:0]   rd_ptr;

    // 空满判断 + 读数据（组合逻辑）
    assign empty   = (wr_ptr == rd_ptr);
    assign full    = (wr_ptr[ADDR_W] != rd_ptr[ADDR_W]) &&
                     (wr_ptr[ADDR_W-1:0] == rd_ptr[ADDR_W-1:0]);
    assign rd_data = mem[rd_ptr[ADDR_W-1:0]];

    // 写逻辑 + 读逻辑（时序逻辑，共用一个 always）
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wr_ptr <= 0;
            rd_ptr <= 0;
        end
        else begin
            // 写逻辑
            if (!full && wr_en) begin
                mem[wr_ptr[ADDR_W-1:0]] <= wr_data;
                wr_ptr <= wr_ptr + 1;
            end

            // 读逻辑
            if (!empty && rd_en) begin
                rd_ptr <= rd_ptr + 1;
            end
        end
    end

endmodule
