module dds_waveform_gen #(
    parameter PHASE_ACC_WIDTH = 32,
    parameter ROM_ADDR_WIDTH = 10,          //ROM地址位宽
    parameter WAVE_DATA_WIDTH  = 12,          //波形数据位宽
    parameter ROM_INIT_FILE = "dds_sine_rom_1024x12"
)(
    input  wire clk,
    input  wire rst_n,
    input  wire [PHASE_ACC_WIDTH - 1:0] phase_i,    //来自相位累加器的当前相位
    input  wire [1:0] wave_sel_i,
    output wire [WAVE_DATA_WIDTH - 1:0] wave_data_o //波形幅度值输出
);

// 常量定义
localparam [1:0] WAVE_SEL_SINE     = 2'd0;          // 0 = 正弦波（查表）
localparam [1:0] WAVE_SEL_SQUARE   = 2'd1;          // 1 = 方波
localparam [1:0] WAVE_SEL_TRIANGLE = 2'd2;          // 2 = 三角波
localparam [1:0] WAVE_SEL_SAWTOOTH = 2'd3;          // 3 = 锯齿波

localparam [WAVE_DATA_WIDTH - 1:0] WAVE_DATA_MAX = {WAVE_DATA_WIDTH{1'b1}}; //满量程
localparam [WAVE_DATA_WIDTH - 1:0] WAVE_DATA_MIN = {WAVE_DATA_WIDTH{1'b0}}; //0

// 相位截断 ROM查表
wire [ROM_ADDR_WIDTH - 1:0] rom_addr_w;
wire [WAVE_DATA_WIDTH - 1:0] sine_data_w;
assign rom_addr_w = phase_i[PHASE_ACC_WIDTH-1-: ROM_ADDR_WIDTH];        //取高10位

dds_sine_rom #(                                     // 例化正弦查找表子模块
    .ROM_ADDR_WIDTH (ROM_ADDR_WIDTH),               // 参数透传：地址位宽
    .ROM_DATA_WIDTH (WAVE_DATA_WIDTH),              // 参数透传：数据位宽
    .ROM_INIT_FILE  (ROM_INIT_FILE)                 // 参数透传：初始化文件名
)u_dds_sine_rom (                                  
    .clk        (clk        ),                      
    .rom_addr_i (rom_addr_w ),                      // 地址输入
    .rom_data_o (sine_data_w)                       // 数据输出
);

// 组合逻辑切换波形
wire square_data_w;
wire [WAVE_DATA_WIDTH-1:0] sawtooth_data_w;
wire [WAVE_DATA_WIDTH:0] triangle_index_w;
wire [WAVE_DATA_WIDTH-1:0] triangle_data_w;

// 方波 -- 根据当前幅度值走没走过半圈
assign square_data_w = phase_i[PHASE_ACC_WIDTH - 1];    //最大值除2
// 锯齿波 -- 取高D位
assign sawtooth_data_w = phase_i[PHASE_ACC_WIDTH-1 -:WAVE_DATA_WIDTH];
// 三角波 -- 取高(D+1)位，最高位判断是在前半圈还是后半圈，低D位是线性斜坡
assign triangle_index_w = phase_i[PHASE_ACC_WIDTH-1 -:(WAVE_DATA_WIDTH+1)];
assign triangle_data_w = triangle_index_w[WAVE_DATA_WIDTH] ? ~triangle_index_w[WAVE_DATA_WIDTH-1:0] : triangle_index_w[WAVE_DATA_WIDTH-1:0];

// 延迟一拍，使信号对齐 -- 这是因为ROM是同步读，比组合逻辑慢一拍
reg [WAVE_DATA_WIDTH-1:0] square_data_d1_r;         // 方波延迟 1 拍
reg [WAVE_DATA_WIDTH-1:0] sawtooth_data_d1_r;       // 锯齿波延迟 1 拍
reg [WAVE_DATA_WIDTH-1:0] triangle_data_d1_r;       // 三角波延迟 1 拍
reg [1:0]                 wave_sel_d1_r;            // 选择信号也要延迟 1 拍，否则切换瞬间会选到错位的数据

always @(posedge clk or negedge rst_n) begin    
    if (!rst_n) begin                             
        square_data_d1_r   <= WAVE_DATA_MIN;        
        sawtooth_data_d1_r <= WAVE_DATA_MIN;        
        triangle_data_d1_r <= WAVE_DATA_MIN;        
        wave_sel_d1_r      <= WAVE_SEL_SINE;        
    end else begin                                  
        square_data_d1_r   <= square_data_w ? WAVE_DATA_MAX : WAVE_DATA_MIN; // 1 位电平展开成满量程幅度码
        sawtooth_data_d1_r <= sawtooth_data_w;      // 锯齿波打拍
        triangle_data_d1_r <= triangle_data_w;      // 三角波打拍
        wave_sel_d1_r      <= wave_sel_i;           // 选择信号打拍，与数据同步
    end
end

// 波形多路选择器
reg [WAVE_DATA_WIDTH - 1:0] wave_data_mux_c;

always @(*) begin
  case(wave_sel_d1_r)
    WAVE_SEL_SINE     : wave_data_mux_c = sine_data_w;
    WAVE_SEL_SQUARE   : wave_data_mux_c = square_data_d1_r;
    WAVE_SEL_TRIANGLE : wave_data_mux_c = triangle_data_d1_r;
    WAVE_SEL_SAWTOOTH : wave_data_mux_c = sawtooth_data_d1_r;
    default: wave_data_mux_c = sine_data_w;
  endcase
end

assign wave_data_o = wave_data_mux_c;

endmodule