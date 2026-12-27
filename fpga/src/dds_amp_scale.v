module dds_amp_scale #(
    parameter WAVE_DATA_WIDTH = 12,
    parameter GAIN_WIDTH = 8            //增益字位宽
)(
    input  wire clk,
    input  wire rst_n,
    input  wire [WAVE_DATA_WIDTH - 1:0] wave_data_i,
    input  wire [GAIN_WIDTH - 1:0] amplitude_scale_i,
    output wire [WAVE_DATA_WIDTH - 1:0] wave_data_o         //缩放后的波形幅度值
);

// 参数计算 -- 位宽计算：乘法结果位宽 = 两个乘数位宽之和
localparam integer CENTERED_WIDTH = WAVE_DATA_WIDTH + 1;
localparam integer GAIN_SIGNED_WIDTH = GAIN_WIDTH + 1;
localparam integer PRODUCT_WIDTH = CENTERED_WIDTH + GAIN_SIGNED_WIDTH;
localparam signed [PRODUCT_WIDTH-1:0] WAVE_DATA_MID = (1 << (WAVE_DATA_WIDTH-1));       //直流中点

// 组合运算链：去中点 → 乘增益 → 右移归一 → 加回中点
wire signed [PRODUCT_WIDTH - 1:0] centered_w;       //去掉直流后的有符号波形
wire signed [PRODUCT_WIDTH - 1:0] gain_signed_w;      //扩成有符号后的增益
wire signed [PRODUCT_WIDTH - 1:0] product_w;      //乘积
wire signed [PRODUCT_WIDTH - 1:0] scaled_w;       //右移归一化后的结果
wire signed [PRODUCT_WIDTH - 1:0] restored_w;     //加上直流后的结果

// $signed({1'b0,x}) 把无符号数安全提升为有符号数
assign centered_w = $signed({1'b0,wave_data_i}) - WAVE_DATA_MID;
assign gain_signed_w = $signed({1'b0,amplitude_scale_i});
assign product_w = centered_w * gain_signed_w;
assign scaled_w = (product_w + (1 <<< (GAIN_WIDTH-1))) >>> GAIN_WIDTH;    //右移
assign restored_w = scaled_w + WAVE_DATA_MID;

// 输出
reg [WAVE_DATA_WIDTH - 1:0] wave_data_r;
always @(posedge clk or negedge rst_n) begin
  if(!rst_n) begin
    wave_data_r <= WAVE_DATA_MID[WAVE_DATA_WIDTH - 1:0];
  end else begin
    wave_data_r <= restored_w[WAVE_DATA_WIDTH - 1:0];
  end
end

assign wave_data_o = wave_data_r;

endmodule