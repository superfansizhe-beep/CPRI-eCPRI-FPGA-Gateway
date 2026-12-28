`timescale 1ns/1ps
module tb_trace;
    reg clk, rst_n, iq_valid, bf_done;
    reg [31:0] iq_word;
    wire tx_valid, tx_sop, tx_eop; wire [7:0] tx_data;
    ecpri_tx_simple u_dut(.clk(clk),.rst_n(rst_n),.iq_valid(iq_valid),.iq_word(iq_word),
        .bf_done(bf_done),.tx_valid(tx_valid),.tx_data(tx_data),.tx_sop(tx_sop),.tx_eop(tx_eop));
    initial clk=0; always #5 clk=~clk;
    integer i; reg [31:0] v;
    // 每拍打印关键信号
    always @(posedge clk) begin
        $display("t=%0t | rst=%b bf=%b iv=%b iw=%h | st=%0d hi=%0d li=%0d ii=%0d biw=%0d | tv=%b td=%h sop=%b eop=%b",
                 $time, rst_n, bf_done, iq_valid, iq_word,
                 u_dut.state, u_dut.hdr_idx, u_dut.load_idx, u_dut.iq_idx, u_dut.byte_in_word,
                 tx_valid, tx_data, tx_sop, tx_eop);
    end
    initial begin
        iq_valid=0;bf_done=0;iq_word=0;rst_n=0; repeat(3)@(posedge clk); rst_n=1;@(posedge clk);
        v=32'h1000; @(negedge clk); bf_done=1; iq_valid=1; iq_word=v; v=v+1;
        @(posedge clk); @(negedge clk); bf_done=0;
        for(i=0;i<14;i=i+1) begin iq_valid=1; iq_word=v; v=v+1; @(posedge clk); @(negedge clk); end
        iq_valid=0;
        repeat(90) @(posedge clk);
        $finish;
    end
endmodule
