module fft_avalon #(
    parameter CLK_FREQ_HZ = 50_000_000,
    parameter FFT_SAMPLE_RATE_HZ = 10_240,          //FFT的采样率
    parameter LOG2_FFT_LEN = 10,        //log2(FFT点数)
    parameter INPUT_WIDTH = 10,         //输入样本位宽
    parameter INPUT_SCALE_SHIFT = 5,    //缩放左移位数
    parameter DATA_WIDTH = 16,          //内部实/虚部位宽（≥INPUT_WIDTH+SCALE+1）,Q15格式
    parameter WINDOW_ENABLE     = 1,    // 1=加窗；0=矩形窗
    parameter OUTPUT_HALF_ONLY  = 1,    // 1=只出前N/2点（实输入后半为共轭镜像）
    parameter WINDOW_ROM_FILE   =  "hanning_win_1024_q15.hex",  // 窗系数表
    parameter TWIDDLE_ROM_FILE  = "twiddle_rom_1024_q15.hex"    // 旋转因子表
)(
    input  wire clk,
    input  wire rst_n,
    input  wire [LOG2_FFT_LEN-1:0] avs_address,     //字地址:最高位0 - 结果区，1寄存器区
    input  wire avs_read_en,
    output wire [31:0] avs_readdata,    //读数据
    input  wire avs_write_en,           
    input  wire [31:0] avs_writedata,
    // === ADC样本流
    input  wire signed [INPUT_WIDTH - 1:0] adc_data_i,  //adc有符号样本数据
    input  wire adc_valid_i,
    // === Qsys中断
    output wire ins_irq_o               //电平中断
);

// 常量声明区
localparam FFT_LEN       = 1 << LOG2_FFT_LEN;   // 1024点
localparam RESULT_LEN    = FFT_LEN / 2;         // 实输入只存前半谱：512字
localparam RESULT_ADDR_W = LOG2_FFT_LEN - 1;    // 结果区地址位宽：9位
// 寄存器地址低2位编码
localparam [1:0] REG_CTRL = 2'd0,       //512
                 REG_STATUS = 2'd1,     //513
                 REG_FRAME_CNT = 2'd2;  //514
localparam [31:0] ID_CODE = 32'h4646_5431;      //只读   0x46465431="FFT1"（上电读它自检地址映射）

// 内部信号声明
reg        ctrl_run_r;      // CTRL.bit0：总使能（复位=0，CPU写1开跑）
reg        ctrl_irq_en_r;   // CTRL.bit1：中断使能
reg        frame_done_r;    // STATUS.bit0：帧就绪（硬件置1，CPU写1清0）
reg [31:0] frame_cnt_r;     // 完成帧计数器
// 门闩：帧就绪期间不许开新帧 → CPU读缓存时硬件冻结，永不撕帧
wire engine_enable_w = ctrl_run_r && !frame_done_r;

wire                          sample_square_w;   // 采样方波（同域"软节拍"）
reg                           sample_square_d1_r;// 方波打一拍（沿检测用）
wire                          sample_tick_w;     // 1拍宽采样节拍=方波上升沿
reg  signed [INPUT_WIDTH-1:0] fft_s_data_r;      // 抓到的样本
reg                           fft_s_valid_r;     // 抓取有效（单拍脉冲）

// 模块实例化
square_gen #(
    .CLK_FREQ_HZ (CLK_FREQ_HZ)  //系统时钟频率
)u_square_gen(
    .clk      (clk      ),
    .rst_n    (rst_n    ),
    .freq_hz_i(FFT_SAMPLE_RATE_HZ),        //目标方波频率
    .en_i     (ctrl_run_r),                //输出使能
    .square_o (sample_square_w)
);

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) sample_square_d1_r <= 1'b0;
    else        sample_square_d1_r <= sample_square_w;  // 记住上一拍电平
end
// 上升沿 = 本拍1 & 上拍0；每个方波周期恰好1个tick → tick频率=fs
assign sample_tick_w = sample_square_w & ~sample_square_d1_r;

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        fft_s_data_r  <= {INPUT_WIDTH{1'b0}};
        fft_s_valid_r <= 1'b0;
    end else begin
        fft_s_valid_r <= 1'b0;                   // 默认无货
        if (sample_tick_w && adc_valid_i) begin  // 节拍到 & 门口有新样本
            fft_s_data_r  <= adc_data_i;         // 抓走"此刻最新"样本（原子，不撕裂）
            fft_s_valid_r <= 1'b1;               
        end
    end
end

// FFT
wire signed [DATA_WIDTH-1:0] spec_re_w, spec_im_w; // 频点实/虚部
wire [LOG2_FFT_LEN-1:0]      spec_bin_w;           // 频点号
wire                         spec_valid_w;         // 出货有效
wire                         spec_last_w;          // 帧尾脉冲
wire                         fft_s_ready_w;        // 收货窗口（此处仅观测用）

fft_engine_radix2 #(
    .LOG2_FFT_LEN      (LOG2_FFT_LEN     ),        //log2(FFT点数)
    .INPUT_WIDTH       (INPUT_WIDTH      ),         //输入样本位宽
    .DATA_WIDTH        (DATA_WIDTH       ),          //内部实/虚部位宽（≥INPUT_WIDTH+SCALE+1）,Q15格式
    .INPUT_SCALE_SHIFT (INPUT_SCALE_SHIFT),    //缩放左移位数
    .WINDOW_ENABLE     (WINDOW_ENABLE    ),    // 1=加窗；0=矩形窗
    .WINDOW_ROM_FILE   (WINDOW_ROM_FILE  ),  // 窗系数表
    .TWIDDLE_ROM_FILE  (TWIDDLE_ROM_FILE ),  // 旋转因子表
    .OUTPUT_HALF_ONLY  (OUTPUT_HALF_ONLY )   // 1=只出前N/2点（实输入后半为共轭镜像）
)u_fft_engine_radix2(
    .clk           (clk           ),
    .rst_n         (rst_n         ),
    .enable_i      (engine_enable_w), // 1=自动连续"采帧→算帧→出帧"
    .s_data_i      (fft_s_data_r),    //有符号样本数据
    .s_valid_i     (fft_s_valid_r),   //样本有效 -- s_valid_i的节拍决定了FFT的采样率，也决定了频率的分辨率k = fs/N
    .s_ready_o     (fft_s_ready_w),   // 本拍收货否
    .m_re_o        (spec_re_w),       // 频点实部
    .m_im_o        (spec_im_w),       // 频点虚部
    .m_bin_o       (spec_bin_w),      // 频点序号k（频率=k·fs/N）
    .m_valid_o     (spec_valid_w),    // 输出有效
    .m_frame_last_o(spec_last_w)      // 帧尾（最后一个频点）
);

// 结果缓存：512X32双口RAM
reg [31:0] result_ram [0:RESULT_LEN-1];  // 每字={re,im}
reg [31:0] result_rdata_r;               // Avalon侧同步读寄存器（1拍延迟）

always @(posedge clk) begin              // 写口：引擎出货拍写入对应bin
    if (spec_valid_w)
        result_ram[spec_bin_w[RESULT_ADDR_W-1:0]] <= {spec_re_w, spec_im_w};
end
always @(posedge clk)                    // 读口：CPU地址同步读
    result_rdata_r <= result_ram[avs_address[RESULT_ADDR_W-1:0]];

// 寄存器写 + 门闩握手（帧就绪/清除）
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        ctrl_run_r    <= 1'b0;           // 复位默认停机（想上电自跑改成1'b1）
        ctrl_irq_en_r <= 1'b0;
        frame_done_r  <= 1'b0;
        frame_cnt_r   <= 32'd0;
    end else begin
        // ---- CPU写寄存器区（最高地址位=1）----
        if (avs_write_en && avs_address[LOG2_FFT_LEN-1]) begin
            case (avs_address[1:0])
                REG_CTRL:   {ctrl_irq_en_r, ctrl_run_r} <= avs_writedata[1:0]; // bit1,bit0
                REG_STATUS: if (avs_writedata[0])
                                frame_done_r <= 1'b0;   // 写1清：放行下一帧
                default: ;                              // 只读地址，写了不理
            endcase
        end
        // ---- 硬件置位（写在case之后：同拍冲突时置1优先，事件绝不丢）----
        if (spec_last_w) begin           // 本帧最后一个频点已入缓存
            frame_done_r <= 1'b1;        // 挂牌"饭好了"→引擎随即被门闩挡住
            frame_cnt_r  <= frame_cnt_r + 32'd1;  // 帧计数（CPU可查新鲜度）
        end
    end
end

// Avalon读
reg [31:0] reg_rdata;                    // 寄存器区读值（组合）
always @* begin
    case (avs_address[1:0])
        REG_CTRL:      reg_rdata = {30'd0, ctrl_irq_en_r, ctrl_run_r};
        REG_STATUS:    reg_rdata = {31'd0, frame_done_r};
        REG_FRAME_CNT: reg_rdata = frame_cnt_r;
        default:       reg_rdata = ID_CODE;   // 515及未定义地址：读出"FFT1"
    endcase
end

assign avs_readdata = avs_address[LOG2_FFT_LEN-1] ? reg_rdata : result_rdata_r;

// 中断：电平型，清STATUS自动撤销（不用中断就别在Qsys里连IRQ，轮询即可）
assign ins_irq_o = ctrl_irq_en_r & frame_done_r;

endmodule