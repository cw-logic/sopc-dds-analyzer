module sample_offset_to_signed #(
    parameter ADC_DATA_WIDTH = 10
)(
    input  wire [ADC_DATA_WIDTH-1:0] s_data_i,
    input  wire s_valid_i,
    output wire signed [ADC_DATA_WIDTH-1:0] m_data_o,
    output wire m_valid_o
);

assign m_data_o = {~s_data_i[ADC_DATA_WIDTH-1],s_data_i[ADC_DATA_WIDTH-2:0]};       //符号位等于最高位取反
assign m_valid_o = s_valid_i;

endmodule