//============================================================================
// ecpri_bfm.v
//----------------------------------------------------------------------------
// eCPRI / 以太网 byte-stream 侧 BFM。
//
// monitor_pkgs：采集 DUT 出口(c2e_tx_*)的 eCPRI 包，逐包校验：
//   - 通用头：Octet1==0x10(Version=1)、Octet2 MsgType==0x2(U-plane)
//   - PayloadSize == 61 (0x003D)
//   - seq_id 单调递增（从 0 起）
//   - 60 字节 IQ 载荷：按大端拼回 15 个 32bit 字，与期望值逐字比对
//
// inject_pkgs：往 DUT 入口(e2c_rx_*)注入 num_pkgs 个 eCPRI 包，
//   IQ 从 start_iq 起，每字 +1，每包内 15 字、跨包连续递增。
//============================================================================
module ecpri_bfm (
    input  wire eth_clk,
    input  wire eth_rst_n
);

    localparam IQ_PER_BF = 15;

    //==================================================================
    // 监视出口包并校验
    //==================================================================
    task monitor_pkgs;
        input  integer num_pkgs;        // 要校验的包数
        input  [31:0] exp_start_iq;     // 第 1 包第 1 个 IQ 字的期望值
        output reg    pass;
        integer  p, b, i;
        reg [7:0] o1, o2, o3, o4, seq;
        reg [31:0] exp_iq;
        reg [31:0] got_word;
        reg [7:0]  paybytes [0:63];
        reg        in_pkt;
        integer    bidx;
        reg [7:0]  exp_seq;
        begin
            pass    = 1'b1;
            exp_iq  = exp_start_iq;
            exp_seq = 8'd0;
            p = 0;
            in_pkt = 1'b0;
            bidx = 0;
            // 持续采直到收满 num_pkgs 个完整包
            while (p < num_pkgs) begin
                @(posedge eth_clk);
                if (tb_gateway.c2e_tx_valid_out) begin
                    paybytes[bidx] = tb_gateway.c2e_tx_data_out;
                    bidx = bidx + 1;
                    if (tb_gateway.c2e_tx_eop_out) begin
                        // 一个完整包采完，校验
                        o1  = paybytes[0];
                        o2  = paybytes[1];
                        o3  = paybytes[2];
                        o4  = paybytes[3];
                        seq = paybytes[4];
                        // 校验头
                        if (o1 !== 8'h10) begin
                            $display("  [eCPRI-FAIL] pkg%0d Octet1: got %h exp 10", p, o1);
                            pass = 1'b0;
                        end
                        if (o2[3:0] !== 4'h2) begin
                            $display("  [eCPRI-FAIL] pkg%0d MsgType: got %h exp 2", p, o2[3:0]);
                            pass = 1'b0;
                        end
                        if ({o3, o4} !== 16'h003D) begin
                            $display("  [eCPRI-FAIL] pkg%0d PayloadSize: got %h exp 003D", p, {o3,o4});
                            pass = 1'b0;
                        end
                        if (seq !== exp_seq) begin
                            $display("  [eCPRI-FAIL] pkg%0d seq: got %h exp %h", p, seq, exp_seq);
                            pass = 1'b0;
                        end
                        // 校验 60 字节 IQ 载荷 (offset 5..64)，拼 15 个字
                        for (i = 0; i < IQ_PER_BF; i = i + 1) begin
                            got_word = {paybytes[5 + i*4], paybytes[6 + i*4],
                                        paybytes[7 + i*4], paybytes[8 + i*4]};
                            if (got_word !== exp_iq) begin
                                $display("  [eCPRI-FAIL] pkg%0d IQ[%0d]: got %h exp %h",
                                         p, i, got_word, exp_iq);
                                pass = 1'b0;
                            end
                            exp_iq = exp_iq + 32'h1;
                        end
                        exp_seq = exp_seq + 8'd1;
                        p  = p + 1;
                        bidx = 0;
                    end
                end
            end
        end
    endtask

    //==================================================================
    // 往入口注入 eCPRI 包
    //==================================================================
    task inject_pkgs;
        input  integer num_pkgs;
        input  [31:0] start_iq;
        output reg [31:0] end_iq;
        integer p, i;
        reg [31:0] iq_val;
        reg [7:0] seq_val;
        reg [7:0] byte_out;
        begin
            iq_val  = start_iq;
            seq_val = 8'd0;
            for (p = 0; p < num_pkgs; p = p + 1) begin
                // Octet1..4 + seq
                @(posedge eth_clk);
                tb_gateway.e2c_rx_valid_drv = 1'b1;
                tb_gateway.e2c_rx_sop_drv   = 1'b1;
                tb_gateway.e2c_rx_eop_drv   = 1'b0;
                tb_gateway.e2c_rx_data_drv  = 8'h10;     // Version=1
                @(posedge eth_clk);
                tb_gateway.e2c_rx_sop_drv   = 1'b0;
                tb_gateway.e2c_rx_data_drv  = 8'h02;     // MsgType=U-plane
                @(posedge eth_clk);
                tb_gateway.e2c_rx_data_drv  = 8'h00;     // PayloadSize[15:8]
                @(posedge eth_clk);
                tb_gateway.e2c_rx_data_drv  = 8'h3D;     // PayloadSize[7:0]
                @(posedge eth_clk);
                tb_gateway.e2c_rx_data_drv  = seq_val;   // seq_id
                seq_val = seq_val + 8'd1;
                // 15 个 IQ 字 × 4 字节，大端
                for (i = 0; i < IQ_PER_BF; i = i + 1) begin
                    @(posedge eth_clk);
                    tb_gateway.e2c_rx_data_drv = iq_val[31:24];
                    @(posedge eth_clk);
                    tb_gateway.e2c_rx_data_drv = iq_val[23:16];
                    @(posedge eth_clk);
                    tb_gateway.e2c_rx_data_drv = iq_val[15:8];
                    @(posedge eth_clk);
                    tb_gateway.e2c_rx_data_drv = iq_val[7:0];
                    // 最后一字节拉 EOP
                    if (i == IQ_PER_BF - 1)
                        tb_gateway.e2c_rx_eop_drv = 1'b1;
                    iq_val = iq_val + 32'h1;
                end
                @(posedge eth_clk);
                tb_gateway.e2c_rx_eop_drv   = 1'b0;
            end
            @(posedge eth_clk);
            tb_gateway.e2c_rx_valid_drv = 1'b0;
            end_iq = iq_val;
        end
    endtask

endmodule
