module dft_single_bin #(
    parameter DATA_WIDTH = 10,      //输入采样位宽
    parameter PHASE_ACC_WIDTH = 32, //相位累加器位宽
    parameter LUT_ADDR_WIDTH = 10,  //正弦波表地址位宽：表长1024
    parameter LUT_DATA_WIDTH = 16,  //正弦表数据位宽：Q15格式
    parameter ACC_WIDTH = 42,       // 累加器位宽：26位乘积+16位增长，最长支持65535点帧
    parameter LUT_INIT_FILE   = "sine_lut_1024_q15.hex"   // 正弦表初始化文件名
)(
    input  wire clk,
    input  wire rst_n,
    input  wire frame_start_i,      //帧起始脉冲
    input  wire [PHASE_ACC_WIDTH - 1:0] ftw_i,      // 本通道频率控制字
    input  wire signed [DATA_WIDTH-1:0]     s_data_i,      // 有符号采样值
    input  wire                             s_valid_i,      //采样值有效
    output wire signed [ACC_WIDTH-1:0]      acc_re_o,      // 实部累加器  Σ x·cos（活值，帧末由上层锁存）
    output wire signed [ACC_WIDTH-1:0]      acc_im_o       // 虚部累加器 -Σ x·sin（活值，帧末由上层锁存） 
);

// NCO相位累加器+查表地址
reg [PHASE_ACC_WIDTH - 1:0] phase_acc_r;
reg signed [DATA_WIDTH - 1:0] data_hold_r;      //采样保持寄存器
reg valid_d1_r;    // 有效标志打1拍：与 ROM 出数同步
reg valid_d2_r;    // 有效标志打2拍：与乘积寄存器同步
wire [LUT_ADDR_WIDTH-1:0] lut_addr_sin_w; // sin 查表地址
wire [LUT_ADDR_WIDTH-1:0] lut_addr_cos_w; // cos 查表地址

assign lut_addr_sin_w = phase_acc_r[PHASE_ACC_WIDTH-1-:LUT_ADDR_WIDTH];     //取高10位做地址
assign lut_addr_cos_w = lut_addr_sin_w + {2'b01,{(LUT_ADDR_WIDTH - 2){1'b0}}};// +256 = +90°：cosθ=sin(θ+90°)，加法自然回绕

always @(posedge clk or negedge rst_n) begin
  if(!rst_n) begin
    phase_acc_r <= {PHASE_ACC_WIDTH{1'b0}};
    data_hold_r <= {DATA_WIDTH{1'b0}};
  end else if(frame_start_i) begin
    phase_acc_r <= {PHASE_ACC_WIDTH{1'b0}};     //帧起始，相位归零
  end else if(s_valid_i) begin
    phase_acc_r <= phase_acc_r + ftw_i;     //每来一个样本相位走一步
    data_hold_r <= s_data_i;                // 同拍锁存样本：下一拍它将与 ROM 输出“同拍相遇”
  end
end

// 正弦表查表（有1拍延迟）
reg signed [LUT_DATA_WIDTH-1:0] sine_lut_mem [0:(1<<LUT_ADDR_WIDTH)-1]; // 正弦表存储体
initial $readmemh(LUT_INIT_FILE, sine_lut_mem);        // 从 hex 初始化
reg signed [LUT_DATA_WIDTH-1:0] lut_sin_r;             // 本振 sin 输出寄存器（Q15）
reg signed [LUT_DATA_WIDTH-1:0] lut_cos_r;             // 本振 cos 输出寄存器（Q15）

always @(posedge clk) begin
  lut_sin_r <= sine_lut_mem[lut_addr_sin_w];
  lut_cos_r <= sine_lut_mem[lut_addr_cos_w];
end

// 两路乘法
reg signed [DATA_WIDTH + LUT_DATA_WIDTH - 1:0] prod_re_r;  // I 路乘积：x·cos（26位）
reg signed [DATA_WIDTH+LUT_DATA_WIDTH-1:0] prod_im_r;  // Q 路乘积：x·sin（26位）

always @(posedge clk or negedge rst_n) begin
  if(!rst_n) begin
    valid_d1_r <= 1'b0;
    valid_d2_r <= 1'b0;
    prod_re_r  <= {(DATA_WIDTH+LUT_DATA_WIDTH){1'b0}};
    prod_im_r  <= {(DATA_WIDTH+LUT_DATA_WIDTH){1'b0}};
  end else begin
    valid_d1_r <= s_valid_i;        // 有效标志随数据走过“查表级”
    valid_d2_r <= valid_d1_r;       // 再走过“乘法级”——标志和数据永远同行
    if(valid_d1_r) begin
      prod_re_r <= data_hold_r * lut_cos_r;
      prod_im_r <= data_hold_r * lut_sin_r;
    end
  end
end

// 累加
reg signed [ACC_WIDTH - 1:0] acc_re_r;      // Σ x·cos —— X(f) 实部
reg signed [ACC_WIDTH - 1:0] acc_im_r;      // -Σ x·sin —— X(f) 虚部

always @(posedge clk or negedge rst_n) begin
  if(!rst_n) begin
    acc_re_r <= {ACC_WIDTH{1'b0}};
    acc_im_r <= {ACC_WIDTH{1'b0}};
  end else if(frame_start_i) begin
    acc_re_r <= {ACC_WIDTH{1'b0}};
    acc_im_r <= {ACC_WIDTH{1'b0}};
  end else if(valid_d2_r) begin
    acc_re_r <= acc_re_r + prod_re_r;
    acc_im_r <= acc_im_r - prod_im_r;
  end
end

assign acc_re_o = acc_re_r;
assign acc_im_o = acc_im_r;

endmodule   