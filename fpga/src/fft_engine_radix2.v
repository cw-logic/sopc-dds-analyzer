//============================================================================
// fft_engine_radix2.v —— 迭代式基-2 DIT 定点 FFT 引擎
// 引擎只在装载期收样本，运算/出货期 ready=0，上游样本自然丢弃——
// 频谱仪是"抓拍"模式，帧间丢样本无害；以后要不断流再升级乒乓RAM，接口不变。
// 【缩放约定】每级÷2，共log2(N)级 ⇒ 总缩放1/N，输出=X[k]/N
//============================================================================
module fft_engine_radix2 #(
    parameter LOG2_FFT_LEN = 10,        //log2(FFT点数)
    parameter INPUT_WIDTH = 10,         //输入样本位宽
    parameter DATA_WIDTH = 16,          //内部实/虚部位宽（≥INPUT_WIDTH+SCALE+1）,Q15格式
    parameter INPUT_SCALE_SHIFT = 5,    //缩放左移位数
    parameter WINDOW_ENABLE     = 1,    // 1=加窗；0=矩形窗
    parameter WINDOW_ROM_FILE   =  "hanning_win_1024_q15.hex",  // 窗系数表
    parameter TWIDDLE_ROM_FILE  = "twiddle_rom_1024_q15.hex" ,  // 旋转因子表
    parameter OUTPUT_HALF_ONLY  = 1     // 1=只出前N/2点（实输入后半为共轭镜像）
)(
    input  wire clk,
    input  wire rst_n,
    input  wire enable_i,       // 1=自动连续"采帧→算帧→出帧"
    input  wire signed [INPUT_WIDTH - 1:0] s_data_i,    //有符号样本数据
    input  wire s_valid_i,      //样本有效 -- s_valid_i的节拍决定了FFT的采样率，也决定了频率的分辨率k = fs/N
    output wire s_ready_o,      // 本拍收货否
    output wire signed [DATA_WIDTH-1:0]  m_re_o,    // 频点实部
    output wire signed [DATA_WIDTH-1:0]  m_im_o,    // 频点虚部
    output wire [LOG2_FFT_LEN-1:0]       m_bin_o,   // 频点序号k（频率=k·fs/N）
    output wire                          m_valid_o, // 输出有效
    output wire                          m_frame_last_o // 帧尾（最后一个频点）
);

// 常量定义
localparam FFT_LEN = 1<<LOG2_FFT_LEN;   //FFT点数
localparam HALF_LEN   = FFT_LEN / 2;    // N/2：每级蝶形数/旋转因子数
localparam CPLX_WIDTH = 2 * DATA_WIDTH; // RAM每格宽度={实部,虚部}
localparam DUMP_LEN = OUTPUT_HALF_ONLY ? HALF_LEN : FFT_LEN;

// 状态机定义
// 一帧的四个阶段
localparam [1:0] S_IDLE = 2'd0,   // 待命
                 S_LOAD = 2'd1,   // 装载
                 S_RUN  = 2'd2,   // 蝶形运算
                 S_DUMP = 2'd3;   // 出货

// 蝶形微状态机：6拍完成1个蝶形（"读A→收A呈B→收B→乘→写A→写B"）
localparam [2:0] B_READ_A = 3'd0, // 拍1：呈上翼地址
                 B_READ_B = 3'd1, // 拍2：收A数据，呈下翼地址
                 B_CAPT_B = 3'd2, // 拍3：收B数据
                 B_MULT   = 3'd3, // 拍4：4个实数乘法寄存一拍
                 B_WR_A   = 3'd4, // 拍5：写回A'=(A+W·B)/2
                 B_WR_B   = 3'd5; // 拍6：写回B'=(A−W·B)/2，推进循环

// 内部信号声明
reg [1:0] state;
reg [LOG2_FFT_LEN:0] load_idx;  // 已收样本数0..N（多1位防回绕）
reg load_p2_valid;              // 流水第2级：本拍有货要写RAM
reg signed [INPUT_WIDTH - 1:0] load_p2_sample; // 流水第2级：样本本体
reg [LOG2_FFT_LEN-1:0]        load_p2_idx;    // 流水第2级：样本序号n
// ---- 蝶形三层循环计数 ----
reg [4:0]                     stage;          // 外层：级 0..LOG2N-1
reg [LOG2_FFT_LEN:0]          group_start;    // 中层：组起始下标（多1位判满）
reg [LOG2_FFT_LEN-1:0]        k;              // 内层：组内蝶形号 0..half-1
reg [2:0]                     bstate;         // 蝶形微状态机
// ---- 蝶形数据寄存器 ----
reg signed [DATA_WIDTH-1:0]   reg_ar, reg_ai; // 上翼A（实/虚）
reg signed [DATA_WIDTH-1:0]   reg_br, reg_bi; // 下翼B（实/虚）
reg signed [2*DATA_WIDTH-1:0] mul_br_wr;      // Br×Wr ┐
reg signed [2*DATA_WIDTH-1:0] mul_bi_wi;      // Bi×Wi │复数乘的
reg signed [2*DATA_WIDTH-1:0] mul_br_wi;      // Br×Wi │4个实数积
reg signed [2*DATA_WIDTH-1:0] mul_bi_wr;      // Bi×Wr ┘
// ---- 出货通道（1拍对齐流水）----
reg [LOG2_FFT_LEN-1:0]        dump_idx;       // 正在呈的读地址
reg [LOG2_FFT_LEN-1:0]        dump_idx_d;     // 延迟1拍：与数据对齐的频点号
reg                           dump_valid_d;   // 延迟1拍：与数据对齐的有效标志

// 位反序函数：输入倒位序输出自然序
function [LOG2_FFT_LEN - 1:0] bit_reverse;      //声明返回值位宽+储存返回值的变量+函数名
    input [LOG2_FFT_LEN - 1:0] idx;
    integer i;
    begin
      for(i=0;i<LOG2_FFT_LEN;i=i+1) begin
        bit_reverse[i] = idx[LOG2_FFT_LEN-1-i];
      end
    end
endfunction

// 蝶形下标与旋转因子序号（纯组合，由三个计数器直接算出）
// C对照：half=1<<s; a=g+k; b=a+half; t=k*(N/2)/half=k<<(LOG2N-1-s)
wire [LOG2_FFT_LEN-1:0] half       = {{(LOG2_FFT_LEN-1){1'b0}},1'b1} << stage; // 蝶形跨距2^stage
wire [LOG2_FFT_LEN:0]   group_size = {half, 1'b0};                     // 组长=2×half（拼位=×2）
wire [LOG2_FFT_LEN-1:0] idx_a      = group_start[LOG2_FFT_LEN-1:0] + k;// 上翼RAM地址
wire [LOG2_FFT_LEN-1:0] idx_b      = idx_a + half;                     // 下翼RAM地址
wire [LOG2_FFT_LEN-2:0] tw_idx     = k << (LOG2_FFT_LEN-1 - stage);    // 因子序号t（k≤half-1保证不溢出）
// 循环边界标志（与C的循环判断一一对应）
wire last_k     = (k == half - 1'b1);                     // 组内最后一个蝶形？
wire last_group = (group_start + group_size == FFT_LEN);  // 本级最后一组？
wire last_stage = (stage == LOG2_FFT_LEN - 1);            // 最后一级？

// 窗函数ROM
wire signed [15:0] win_coeff_q15; 
generate
    if (WINDOW_ENABLE) begin : g_window_rom   // 加窗版：例化系数ROM
        sync_rom #(
            .ADDR_WIDTH (LOG2_FFT_LEN),       // 1024格
            .DATA_WIDTH (16),                 // 每格16位
            .INIT_FILE  (WINDOW_ROM_FILE)     // 汉宁窗Q1.15表
        ) u_window_rom (
            .clk    (clk),
            .addr_i (load_idx[LOG2_FFT_LEN-1:0]), // 地址=已收样本数（自然序）
            .data_o (win_coeff_q15)
        );
    end else begin : g_window_bypass          // 矩形窗版：系数恒≈+1.0
        assign win_coeff_q15 = 16'sd32767;    // 差1/32768的增益，可忽略
    end
endgenerate

// 旋转因子ROM
// W_N^t = e^(−j2πt/N) = cos(2πt/N) − j·sin(2πt/N)
// 负号已在生成脚本算进ROM → 蝶形里直接按 Wr+j·Wi 用，不再手工变号
wire [31:0] twiddle_word;                     // ROM原始读出（打包）
sync_rom #(
    .ADDR_WIDTH (LOG2_FFT_LEN - 1),           // 512格
    .DATA_WIDTH (32),                         // {cos[15:0], −sin[15:0]}
    .INIT_FILE  (TWIDDLE_ROM_FILE)
) u_twiddle_rom (
    .clk    (clk),
    .addr_i (tw_idx),                         // 地址整个蝶形期间稳定（计数器只在拍6末推进）
    .data_o (twiddle_word)
);
wire signed [15:0] tw_re = twiddle_word[31:16]; // Wr=cos（高16位）
wire signed [15:0] tw_im = twiddle_word[15:0];  // Wi=−sin（低16位，负号已含）

// 工作RAM：原位蝶形的"操作台"，1写口+1读口（简单双口）→推断成M9K
// 安全要点：所有"被使用的读数据"都发生在无写冲突的拍——
//           规避片上RAM"同拍读写同地址结果未定义"的坑（时序见微状态机注释）
reg [CPLX_WIDTH-1:0]   work_ram [0:FFT_LEN-1]; // 1024×32：{re,im}
reg [CPLX_WIDTH-1:0]   ram_rdata;              // 同步读出寄存器（1拍延迟）
reg                    ram_we;                 // 写使能（下方always@*组合驱动）
reg [LOG2_FFT_LEN-1:0] ram_waddr;              // 写地址
reg [CPLX_WIDTH-1:0]   ram_wdata;              // 写数据
reg [LOG2_FFT_LEN-1:0] ram_raddr;              // 读地址

always @(posedge clk) begin
    if (ram_we)
        work_ram[ram_waddr] <= ram_wdata;      // 写口
    ram_rdata <= work_ram[ram_raddr];          // 读口：这拍地址，下拍出数
end

// 装载第2级运算：此拍 load_p2_sample 与 win_coeff_q15 恰好对齐（各慢1拍）
// 算式合并：(样本×窗)>>15还原Q1.15，再<<5放大 = 一步右移(15−5)，只丢一次精度
wire signed [INPUT_WIDTH+15:0] win_product   = load_p2_sample * win_coeff_q15;      // 10×16→26位积
wire signed [DATA_WIDTH-1:0]   loaded_sample = win_product >>> (15 - INPUT_SCALE_SHIFT);   // |结果|≤2^14，截到16位安全（见头部不变式）

//------------------------------------------------------------------------
// 蝶形组合运算（用B_MULT拍寄存的4个积，在写回拍拼出A'、B'）
// 复数乘：W·B = (Br·Wr − Bi·Wi) + j(Br·Wi + Bi·Wr)
//------------------------------------------------------------------------
wire signed [2*DATA_WIDTH:0] wb_re_full = mul_br_wr - mul_bi_wi; // 33位：先加减
wire signed [2*DATA_WIDTH:0] wb_im_full = mul_br_wi + mul_bi_wr; // 再统一右移，只丢一次精度
wire signed [DATA_WIDTH+1:0] wb_re = wb_re_full >>> 15;          // 还原Q1.15（|W·B|≤|B|<2^15）
wire signed [DATA_WIDTH+1:0] wb_im = wb_im_full >>> 15;
wire signed [DATA_WIDTH+2:0] sum_re  = reg_ar + wb_re;           // A+W·B
wire signed [DATA_WIDTH+2:0] sum_im  = reg_ai + wb_im;
wire signed [DATA_WIDTH+2:0] diff_re = reg_ar - wb_re;           // A−W·B
wire signed [DATA_WIDTH+2:0] diff_im = reg_ai - wb_im;
// 每级÷2：取[16:1]位 = 右移1位再截到16位（高位由不变式保证是纯符号扩展，可安全丢弃）
wire signed [DATA_WIDTH-1:0] out_a_re = sum_re [DATA_WIDTH:1];   // A'实部
wire signed [DATA_WIDTH-1:0] out_a_im = sum_im [DATA_WIDTH:1];   // A'虚部
wire signed [DATA_WIDTH-1:0] out_b_re = diff_re[DATA_WIDTH:1];   // B'实部
wire signed [DATA_WIDTH-1:0] out_b_im = diff_im[DATA_WIDTH:1];   // B'虚部

// RAM读/写口多路选择（纯组合）：谁在哪个阶段用哪个口，一目了然
always @* begin
    ram_we    = 1'b0;                          // 默认不写
    ram_waddr = {LOG2_FFT_LEN{1'b0}};          // 默认地址（无效）
    ram_wdata = {CPLX_WIDTH{1'b0}};            // 默认数据（无效）
    if (state == S_LOAD && load_p2_valid) begin        // 装载写
        ram_we    = 1'b1;
        ram_waddr = bit_reverse(load_p2_idx);          // 位反序地址（DIT要求）
        ram_wdata = {loaded_sample, {DATA_WIDTH{1'b0}}}; // 实部=加窗样本，虚部=0
    end else if (state == S_RUN && bstate == B_WR_A) begin // 蝶形写上翼
        ram_we    = 1'b1;
        ram_waddr = idx_a;
        ram_wdata = {out_a_re, out_a_im};              // A'=(A+W·B)/2
    end else if (state == S_RUN && bstate == B_WR_B) begin // 蝶形写下翼
        ram_we    = 1'b1;
        ram_waddr = idx_b;
        ram_wdata = {out_b_re, out_b_im};              // B'=(A−W·B)/2
    end
    if (state == S_RUN)                                 // 读口：运算期蝶形读
        ram_raddr = (bstate == B_READ_A) ? idx_a : idx_b; // 拍1呈A址，之后呈B址
    else                                                // 其余时间：出货读
        ram_raddr = dump_idx;                           // （装载期读口空转，读到什么都不用）
end

//------------------------------------------------------------------------
// 主状态机（时序）：一帧的完整生命周期
//------------------------------------------------------------------------
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        state          <= S_IDLE;              // 复位回待命
        load_idx       <= {(LOG2_FFT_LEN+1){1'b0}};
        load_p2_valid  <= 1'b0;
        load_p2_sample <= {INPUT_WIDTH{1'b0}};
        load_p2_idx    <= {LOG2_FFT_LEN{1'b0}};
        stage          <= 5'd0;
        group_start    <= {(LOG2_FFT_LEN+1){1'b0}};
        k              <= {LOG2_FFT_LEN{1'b0}};
        bstate         <= B_READ_A;
        reg_ar <= 0;  reg_ai <= 0;  reg_br <= 0;  reg_bi <= 0;
        mul_br_wr <= 0; mul_bi_wi <= 0; mul_br_wi <= 0; mul_bi_wr <= 0;
        dump_idx       <= {LOG2_FFT_LEN{1'b0}};
        dump_idx_d     <= {LOG2_FFT_LEN{1'b0}};
        dump_valid_d   <= 1'b0;
    end else begin
        load_p2_valid <= 1'b0;                 // 默认：装载流水第2级无货（有货再置1）
        dump_valid_d  <= 1'b0;                 // 默认：出货流水无效（出货时再置1）
        case (state)
        //----------------------------------------------------------------
        S_IDLE: begin                          // 待命：清计数，等使能
            load_idx <= {(LOG2_FFT_LEN+1){1'b0}};
            if (enable_i)
                state <= S_LOAD;               // 使能即开工（自动连续帧）
        end
        //----------------------------------------------------------------
        S_LOAD: begin                          // 装载：收满N个样本
            if (s_valid_i && s_ready_o) begin  // 握手成立=本拍收到1个样本
                load_p2_sample <= s_data_i;    // 流水第1级：暂存样本
                load_p2_idx    <= load_idx[LOG2_FFT_LEN-1:0]; // 记住序号
                load_p2_valid  <= 1'b1;        // 通知第2级下拍干活
                load_idx       <= load_idx + 1'b1; // 计数+1（窗ROM地址同步推进）
            end
            if (load_p2_valid && (load_p2_idx == FFT_LEN-1)) begin
                state       <= S_RUN;          // 最后一个样本本拍已写入→开算
                stage       <= 5'd0;           // 三层循环计数全部归零
                group_start <= {(LOG2_FFT_LEN+1){1'b0}};
                k           <= {LOG2_FFT_LEN{1'b0}};
                bstate      <= B_READ_A;       // 微状态机从"读A"开始
            end
        end
        //----------------------------------------------------------------
        S_RUN: begin                           // 运算：log2(N)级 × N/2蝶形
            case (bstate)
            B_READ_A:                          // 拍1：读口已呈idx_a（见读口mux）
                bstate <= B_READ_B;            //      下拍A的数据到货
            B_READ_B: begin                    // 拍2：A到货；读口已呈idx_b
                reg_ar <= ram_rdata[CPLX_WIDTH-1:DATA_WIDTH]; // 收A实部
                reg_ai <= ram_rdata[DATA_WIDTH-1:0];          // 收A虚部
                bstate <= B_CAPT_B;
            end
            B_CAPT_B: begin                    // 拍3：B到货
                reg_br <= ram_rdata[CPLX_WIDTH-1:DATA_WIDTH]; // 收B实部
                reg_bi <= ram_rdata[DATA_WIDTH-1:0];          // 收B虚部
                bstate <= B_MULT;
            end
            B_MULT: begin                      // 拍4：4个16×16乘法并行打一拍
                mul_br_wr <= reg_br * tw_re;   // （旋转因子从拍2起就稳定了）
                mul_bi_wi <= reg_bi * tw_im;
                mul_br_wi <= reg_br * tw_im;
                mul_bi_wr <= reg_bi * tw_re;
                bstate <= B_WR_A;
            end
            B_WR_A:                            // 拍5：写口正在写A'（见写口mux）
                bstate <= B_WR_B;
            B_WR_B: begin                      // 拍6：写口正在写B'；同拍推进三层循环
                bstate <= B_READ_A;            // 微状态机回起点
                if (!last_k) begin
                    k <= k + 1'b1;             // 内层：组内下一个蝶形
                end else begin
                    k <= {LOG2_FFT_LEN{1'b0}}; // 内层归零
                    if (!last_group) begin
                        group_start <= group_start + group_size; // 中层：下一组
                    end else begin
                        group_start <= {(LOG2_FFT_LEN+1){1'b0}}; // 中层归零
                        if (!last_stage) begin
                            stage <= stage + 1'b1;  // 外层：下一级
                        end else begin
                            state    <= S_DUMP;     // 全部算完→出货
                            dump_idx <= {LOG2_FFT_LEN{1'b0}};
                        end
                    end
                end
            end
            default: bstate <= B_READ_A;       // 防御：异常态回起点
            endcase
        end
        //----------------------------------------------------------------
        S_DUMP: begin                          // 出货：顺序读出频谱（1拍对齐流水）
            dump_valid_d <= 1'b1;              // 本拍呈的地址，下拍数据有效
            dump_idx_d   <= dump_idx;          // 频点号跟着数据延迟1拍
            if (dump_idx == DUMP_LEN-1)
                state <= S_IDLE;               // 最后一个地址已呈出即收工
                                               // （其数据下拍照常输出，不受state影响）
            else
                dump_idx <= dump_idx + 1'b1;   // 下一个频点
        end
        //----------------------------------------------------------------
        default: state <= S_IDLE;              // 防御
        endcase
    end
end

// 输出接线
assign s_ready_o      = (state == S_LOAD) && (load_idx < FFT_LEN); // 只在装载期收货
assign m_re_o         = ram_rdata[CPLX_WIDTH-1:DATA_WIDTH]; // 出货拍读出=频点实部
assign m_im_o         = ram_rdata[DATA_WIDTH-1:0];          // 频点虚部
assign m_bin_o        = dump_idx_d;                         // 与数据对齐的频点号
assign m_valid_o      = dump_valid_d;                       // 与数据对齐的有效
assign m_frame_last_o = dump_valid_d && (dump_idx_d == DUMP_LEN-1); // 帧尾脉冲

endmodule