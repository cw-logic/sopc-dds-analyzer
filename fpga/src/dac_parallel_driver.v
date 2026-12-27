module dac_parallel_driver #(
    parameter DAC_DATA_WIDTH = 10
)(
    input  wire clk,
    input  wire rst_n,
    input  wire [DAC_DATA_WIDTH - 1:0] dac_data_i,
    output reg  [DAC_DATA_WIDTH - 1:0] dac_data_o,
    output wire dac_clk_o       //dac输出时钟
);

// DAC码值中点
localparam [DAC_DATA_WIDTH - 1:0] DAC_MID_CODE = {1'b1,{(DAC_DATA_WIDTH - 1){1'b0}}};

// 数据锁存
always @(posedge clk or negedge rst_n) begin
  if(!rst_n) begin
    dac_data_o <= DAC_MID_CODE;
  end else begin
    dac_data_o <= dac_data_i;
  end
end

// 随路时钟反相输出: 数据在 clk 上升沿变化, DAC 在 dac_clk_o 上升沿(=clk 下降
// 锁存, 两者错开半周期(10ns) —— 锁存瞬间数据必然稳定
assign dac_clk_o = ~clk;

endmodule