module dds_sopc_top(
    input  wire clk,
    // ==== 按键
    input  wire [3:0] key,
    // ==== ADA-107 DAC
    output wire [9:0] dac_wave_data,
    output wire dac_clk,
    // ==== ADA-107 ADC
    input  wire [9:0] adc_signal_data,
    output wire adc_clk,
    output wire adc_oe,
    // ==== 串口
    output wire uart_txd,
    input  wire uart_rxd,
    // ==== lcd1602
    output wire lcd_rw,
    output wire lcd_on,
    output wire lcd_blon,
    output wire lcd_en,
    output wire lcd_rs,
    output wire [7:0]  lcd_dataline
);

wire [9:0] dds_wave_data;
wire [9:0] adc_wave_data;
wire adc_wave_data_valid;
// fft
wire signed [9:0] dft_adc_data;
wire dft_data_valid;

// adc
adc_parallel_capture #(
    .ADC_DATA_WIDTH(10),      //ADC位宽
    .ADC_CLK_INVERT(1),       //反向时钟
    .SYNC_STAGES   (2),       //同步寄存器阶数
    .STARTUP_CYCLES(32)       //上电屏蔽拍数
)u_adc_parallel_capture(
    .clk       (clk),
    .rst_n     (1'b1),
    .adc_data_i(adc_signal_data),
    .adc_clk_o (adc_clk),
    .m_data_o  (adc_wave_data),       //ADC采集的原始数据
    .m_valid_o (adc_wave_data_valid)  //ADC采集的数据有效
);
assign adc_oe = 1'b0;       //ADC使能信号，低电平有效

// 符号位转换
sample_offset_to_signed #(
    .ADC_DATA_WIDTH (10)
)u_sample_offset_to_signed(
    .s_data_i (adc_wave_data),
    .s_valid_i(adc_wave_data_valid),
    .m_data_o (dft_adc_data),
    .m_valid_o(dft_data_valid)
);

// nios system
nios_dds u_nios_dds(
    .clk_clk        (clk),       
    .reset_reset_n  (1'b1), 
    .wave_out_export(dds_wave_data),
    .uart_txd_txd   (uart_txd),  
    .uart_rxd_rxd   (uart_rxd),  
    .key_export     (key),
    .lcd_ctrline_export ({lcd_en,lcd_rs}),
    .lcd_dataline_export(lcd_dataline),
    .adc_data_data(dft_adc_data),
    .adc_data_valid(dft_data_valid)
);

// dac
dac_parallel_driver #(
    .DAC_DATA_WIDTH (10)
)u_dac_parallel_driver(
    .clk       (clk),
    .rst_n     (1'b1),
    .dac_data_i(dds_wave_data),
    .dac_data_o(dac_wave_data),
    .dac_clk_o (dac_clk)     //dac输出时钟
);

// lcd1602
assign lcd_rw = 1'b0;       //恒写
assign lcd_on = 1'b1;
assign lcd_blon = 1'b1;

endmodule