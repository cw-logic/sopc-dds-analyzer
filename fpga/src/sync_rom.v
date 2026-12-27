// ===== 通用同步读ROM
module sync_rom #(
    parameter ADDR_WIDTH = 10,              // 地址位宽（深度 = 2^ADDR_WIDTH）
    parameter DATA_WIDTH = 16,
    parameter INIT_FILE = "rom_init.hex"
)(
    input  wire clk,
    input  wire [ADDR_WIDTH - 1:0] addr_i,  //地址：本拍给
    output reg  [DATA_WIDTH - 1:0] data_o   //地址对应的数据，下拍出
);

// 储存体
reg [DATA_WIDTH - 1:0] mem [0:(1<<ADDR_WIDTH)-1];

// 读文件进ROM
initial begin
  $readmemh(INIT_FILE,mem);
end

// 同步读
always @(posedge clk) begin
  data_o <= mem[addr_i];
end

endmodule