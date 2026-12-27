/******************* 输入信号同步器 *********************/
module sig_sync #(
    parameter SYNC_STAGES = 2,  //同步器级数，默认为2级
    parameter RST_VALUE = 1'b0  //复位期间输出值
)(
    input wire clk,
    input wire rst_n,
    input wire din_async,  //异步输入信号
    output wire dout_sync  //同步输出信号
);

reg [SYNC_STAGES-1:0] sync_chain;  //同步器寄存器链

always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        sync_chain <= RST_VALUE? {SYNC_STAGES{1'b1}}:{SYNC_STAGES{1'b0}};
    end else begin
        sync_chain <= {sync_chain[SYNC_STAGES-2:0],din_async};  //将异步输入信号传递到同步器寄存器链
    end
end

assign dout_sync = sync_chain[SYNC_STAGES-1];  //输出同步后的信号

endmodule
