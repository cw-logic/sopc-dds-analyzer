module dds_avalon #(
    parameter integer PHASE_ACC_WIDTH = 32,
    parameter integer ROM_ADDR_WIDTH  = 10,
    parameter integer WAVE_DATA_WIDTH = 10,
    parameter integer GAIN_WIDTH      = 8,
    parameter         ROM_INIT_FILE   = "dds_sine_rom_1024x10.hex"
)(
    input  wire clk,
    input  wire rst_n,
    // cpu 接口
    input  wire [2:0] avs_address_ctl,      //内部信号更新控制
    input  wire avs_write_en,               //控制位有效
    input  wire [31:0] avs_writedata,       //写入的数据fword
    // ---- Conduit：导出到顶层
    output wire [WAVE_DATA_WIDTH-1:0] wave_data_o
);

// 常量定义 - cpu 往哪个偏移写就更新哪个寄存器
localparam ADDR_EN          = 3'd0;
localparam ADDR_PHASE_CLEAR = 3'd1;
localparam ADDR_FWORD       = 3'd2;
localparam ADDR_PWORD       = 3'd3;
localparam ADDR_WSEL        = 3'd4;
localparam ADDR_GAIN        = 3'd5;

// 内部信号声明
reg  dds_en_i;       //DDS使能
reg  phase_clear_i;  //相位清零
reg  [PHASE_ACC_WIDTH - 1:0] freq_word_i;    //频率控制字
reg  [PHASE_ACC_WIDTH - 1:0] phase_word_i;    //相位控制字 
reg  [1:0] wave_sel_i;   //波形选择
reg  [GAIN_WIDTH - 1:0] amplitude_scale_i;   //幅度缩放

// 更新逻辑
always @(posedge clk or negedge rst_n) begin
  if(!rst_n) begin
    dds_en_i          <= 1'b0;
    phase_clear_i     <= 1'b0;
    freq_word_i       <= {PHASE_ACC_WIDTH{1'b0}};
    phase_word_i      <= {PHASE_ACC_WIDTH{1'b0}};
    wave_sel_i        <= 2'd0;
    amplitude_scale_i <= {GAIN_WIDTH{1'b1}};    //默认满幅
  end else begin
    phase_clear_i     <= 1'b0;      //产生一拍脉冲
    if(avs_write_en) begin
      case(avs_address_ctl)
        ADDR_EN         : dds_en_i          <= avs_writedata[0];
        ADDR_PHASE_CLEAR: phase_clear_i     <= avs_writedata[0];
        ADDR_FWORD      : freq_word_i       <= avs_writedata[PHASE_ACC_WIDTH-1:0];
        ADDR_PWORD      : phase_word_i      <= avs_writedata[PHASE_ACC_WIDTH-1:0];
        ADDR_WSEL       : wave_sel_i        <= avs_writedata[1:0];
        ADDR_GAIN       : amplitude_scale_i <= avs_writedata[GAIN_WIDTH-1:0];
        default: ;
      endcase
    end
  end
end

// dds模块实例化
dds_core #(
    .PHASE_ACC_WIDTH (PHASE_ACC_WIDTH),             // 相位累加器位宽 N
    .ROM_ADDR_WIDTH  (ROM_ADDR_WIDTH ),             // 正弦 ROM 地址位宽 M
    .WAVE_DATA_WIDTH (WAVE_DATA_WIDTH),             // 波形数据位宽 D
    .GAIN_WIDTH      (GAIN_WIDTH     ),              // 幅度增益字位宽
    .ROM_INIT_FILE   (ROM_INIT_FILE  )             // 正弦表文件名
)u_dds_core(
    .clk              (clk              ),
    .rst_n            (rst_n            ),
    .dds_en_i         (dds_en_i         ),       //DDS使能
    .phase_clear_i    (phase_clear_i    ),  //相位清零
    .freq_word_i      (freq_word_i      ),    //频率控制字
    .phase_word_i     (phase_word_i     ),    //相位控制字 
    .wave_sel_i       (wave_sel_i       ),   //波形选择
    .amplitude_scale_i(amplitude_scale_i),   //幅度缩放
    .wave_data_o      (wave_data_o      )     //波形采样输出
);

endmodule