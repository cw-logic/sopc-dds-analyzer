module dds_core #(
    parameter integer PHASE_ACC_WIDTH = 32,             // 相位累加器位宽 N
    parameter integer ROM_ADDR_WIDTH  = 10,             // 正弦 ROM 地址位宽 M
    parameter integer WAVE_DATA_WIDTH = 12,             // 波形数据位宽 D
    parameter integer GAIN_WIDTH      = 8,              // 幅度增益字位宽
    parameter         ROM_INIT_FILE   = "dds_sine_rom_1024x12.hex" // 正弦表文件名
)(
    input  wire clk,
    input  wire rst_n,
    input  wire dds_en_i,       //DDS使能
    input  wire phase_clear_i,  //相位清零
    input  wire [PHASE_ACC_WIDTH - 1:0] freq_word_i,    //频率控制字
    input  wire [PHASE_ACC_WIDTH - 1:0] phase_word_i,    //相位控制字 
    input  wire [1:0] wave_sel_i,   //波形选择
    input  wire [GAIN_WIDTH - 1:0] amplitude_scale_i,   //幅度缩放
    output wire [WAVE_DATA_WIDTH - 1:0] wave_data_o     //波形采样输出
);

// 模块间连线
wire [PHASE_ACC_WIDTH -1:0] phase_w;        //相位累加器 -> 波形发生器
wire [WAVE_DATA_WIDTH - 1:0] wave_raw_w;    //波形发生器 -> 幅度缩放器

// 模块实例化
// 相位累加器
dds_phase_accumulator #(
    .PHASE_ACC_WIDTH (PHASE_ACC_WIDTH)          //相位累加器位宽
)u_dds_phase_accumulator(
    .clk          (clk          ),
    .rst_n        (rst_n        ),
    .en_i         (dds_en_i     ),                       //相位累加器使能
    .phase_clear_i(phase_clear_i),
    .freq_word_i  (freq_word_i  ),    //频率控制字
    .phase_word_i (phase_word_i ),    //相位控制字
    .cur_phase_o  (phase_w      )     //当前信号相位
);
// 波形发生器
dds_waveform_gen #(
    .PHASE_ACC_WIDTH (PHASE_ACC_WIDTH),   
    .ROM_ADDR_WIDTH  (ROM_ADDR_WIDTH ),   //ROM地址位宽
    .WAVE_DATA_WIDTH (WAVE_DATA_WIDTH),   //波形数据位宽
    .ROM_INIT_FILE   (ROM_INIT_FILE  )
)u_dds_waveform_gen(
    .clk        (clk        ),
    .rst_n      (rst_n      ),
    .phase_i    (phase_w    ),    //来自相位累加器的当前相位
    .wave_sel_i (wave_sel_i ),
    .wave_data_o(wave_raw_w )    //波形幅度值输出
);

// 幅度缩放器
dds_amp_scale #(
    .WAVE_DATA_WIDTH (WAVE_DATA_WIDTH),
    .GAIN_WIDTH      (GAIN_WIDTH     )           //增益字位宽
)u_dds_amp_scale(
    .clk              (clk              ),
    .rst_n            (rst_n            ),
    .wave_data_i      (wave_raw_w       ),
    .amplitude_scale_i(amplitude_scale_i),
    .wave_data_o      (wave_data_o      )         //缩放后的波形幅度值
);

endmodule