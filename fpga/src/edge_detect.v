module edge_detect (
    input wire clk,               //时钟
    input wire rst_n,             //复位信号，低有效
    input wire sig_in,            //输入信号
    output wire pos_edge_detected, //检测到上升沿
    output wire neg_edge_detected  //检测到下降沿
);

reg sig_d1;

always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        sig_d1 <= 1'b0;
    end else begin
        sig_d1 <= sig_in;
    end
end

assign pos_edge_detected = sig_in & ~sig_d1; //上升沿检测
assign neg_edge_detected = ~sig_in & sig_d1; //下降沿检测

endmodule
