module dds_sine_rom #(
    parameter ROM_ADDR_WIDTH = 10,          //ROM地址位宽
    parameter ROM_DATA_WIDTH = 12,          //ROM数据位宽
    parameter ROM_INIT_FILE = "dds_sine_rom_1024x12.hex"
)(
    input  wire clk,
    input  wire [ROM_ADDR_WIDTH - 1:0] rom_addr_i,
    output reg  [ROM_DATA_WIDTH - 1:0] rom_data_o       //rom读到的数据
);

localparam integer ROM_DEPTH = (1<<ROM_ADDR_WIDTH);
reg [ROM_DATA_WIDTH - 1:0] sine_rom_mem_r [0:ROM_DEPTH - 1];

// ROM初始化 从bit流加载初始值
initial begin
  $readmemh(ROM_INIT_FILE,sine_rom_mem_r);
end

// 从ROM读数据
always @(posedge clk) begin
  rom_data_o <= sine_rom_mem_r[rom_addr_i];
end

endmodule