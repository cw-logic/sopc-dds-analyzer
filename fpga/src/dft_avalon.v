//============================================================
// dft_avalon.v : dft_single_bin 的 Avalon 总线封装
//   - Avalon-MM Slave : 控制/状态/结果寄存器（字地址 0~8）
//   - Avalon-ST Sink  : 采样数据流输入（可选）
//   - 帧末自动快照结果并置 DONE，解决 acc 活值需定时锁存的问题
//============================================================
module dft_avalon #(
    parameter DATA_WIDTH      = 10,
    parameter PHASE_ACC_WIDTH = 32,
    parameter LUT_ADDR_WIDTH  = 10,
    parameter LUT_DATA_WIDTH  = 16,
    parameter ACC_WIDTH       = 42,
    parameter LUT_INIT_FILE   = "sine_lut_1024_q15.hex"
)(
    // 时钟 / 复位
    input  wire                  csi_clk,
    input  wire                  rsi_reset_n,

    // Avalon-MM Slave（字地址）
    input  wire [3:0]            avs_address,
    input  wire                  avs_write,
    input  wire [31:0]           avs_writedata,
    input  wire                  avs_read,
    output reg  [31:0]           avs_readdata,

    // Avalon-ST 
    input  wire [DATA_WIDTH-1:0] asi_data,
    input  wire                  asi_valid
);

//------------------ 寄存器 ------------------
reg  [31:0]              ftw_reg;
reg  [15:0]              n_samples_reg;
reg                      start_pulse;    // CTRL 写 1 → 单拍 frame_start
reg                      sample_wr;      // SAMPLE 写一次 → 送一个样本
reg  [DATA_WIDTH-1:0]    sample_reg;

reg  [15:0] div_reg;                          // 采样分频比：fs = 50MHz/div_reg，1=全速
reg  [15:0] div_cnt;                          // 分频倒计数器
reg  [31:0] ftw2_reg;                         // 通道2频率控制字（被测谐波）

wire frame_start_w = start_pulse;

always @(posedge csi_clk or negedge rsi_reset_n) begin
    if (!rsi_reset_n) begin
        ftw_reg       <= 32'd0;
        n_samples_reg <= 16'd1024;
        start_pulse   <= 1'b0;
        sample_wr     <= 1'b0;
        sample_reg    <= {DATA_WIDTH{1'b0}};
        div_reg       <= 16'd1;
        ftw2_reg      <= 32'd0;
    end else begin
        start_pulse <= 1'b0;                       // 自清零，形成单拍脉冲
        sample_wr   <= 1'b0;
        if (avs_write) begin
            case (avs_address)
                4'd0: start_pulse   <= avs_writedata[0];          // CTRL.START
                4'd1: ftw_reg       <= avs_writedata;             // FTW
                4'd2: n_samples_reg <= avs_writedata[15:0];       // 帧长 N
                4'd3: begin                                       // SAMPLE：写即送
                    sample_reg <= avs_writedata[DATA_WIDTH-1:0];
                    sample_wr  <= 1'b1;
                end
                4'd7: div_reg  <= avs_writedata[15:0];        // 分频比（0视作1，由驱动层保证不写0）
                4'd8: ftw2_reg <= avs_writedata;              // 通道2 FTW
                default: ;
            endcase
        end
    end
end

// 契约保护：frame_start 当拍强制 valid=0（不与样本同拍）
wire                  dut_valid = (asi_tick | sample_wr) & ~frame_start_w & (state == S_RUN);
wire [DATA_WIDTH-1:0] dut_data  = sample_wr ? sample_reg : asi_data;

always @(posedge csi_clk or negedge rsi_reset_n) begin
    if (!rsi_reset_n)       div_cnt <= 16'd0;             // 复位：归零
    else if (frame_start_w) div_cnt <= 16'd0;             // 启帧：采样栅格与帧起点对齐（相位确定性）
    else if (asi_valid) begin                             // 每来一个上游样本：
        if (div_cnt == 16'd0) div_cnt <= div_reg - 16'd1; //   放行本样本，重装倒计数
        else                  div_cnt <= div_cnt - 16'd1; //   丢弃本样本，继续数
    end
end
wire asi_tick = asi_valid && (div_cnt == 16'd0);          // 分频后的采样使能

//------------------ DFT 核 ------------------
wire signed [ACC_WIDTH-1:0] acc_re_w;
wire signed [ACC_WIDTH-1:0] acc_im_w;

wire signed [ACC_WIDTH-1:0] acc2_re_w;
wire signed [ACC_WIDTH-1:0] acc2_im_w;

dft_single_bin #(
    .DATA_WIDTH      (DATA_WIDTH),
    .PHASE_ACC_WIDTH (PHASE_ACC_WIDTH),
    .LUT_ADDR_WIDTH  (LUT_ADDR_WIDTH),
    .LUT_DATA_WIDTH  (LUT_DATA_WIDTH),
    .ACC_WIDTH       (ACC_WIDTH),
    .LUT_INIT_FILE   (LUT_INIT_FILE)
) u_dft (
    .clk           (csi_clk),
    .rst_n         (rsi_reset_n),
    .frame_start_i (frame_start_w),
    .ftw_i         (ftw_reg[PHASE_ACC_WIDTH-1:0]),
    .s_data_i      (dut_data),
    .s_valid_i     (dut_valid),
    .acc_re_o      (acc_re_w),
    .acc_im_o      (acc_im_w)
);

dft_single_bin #(
    .DATA_WIDTH      (DATA_WIDTH),
    .PHASE_ACC_WIDTH (PHASE_ACC_WIDTH),
    .LUT_ADDR_WIDTH  (LUT_ADDR_WIDTH),
    .LUT_DATA_WIDTH  (LUT_DATA_WIDTH),
    .ACC_WIDTH       (ACC_WIDTH),
    .LUT_INIT_FILE   (LUT_INIT_FILE)
) u_dft2 (
    .clk           (csi_clk),
    .rst_n         (rsi_reset_n),
    .frame_start_i (frame_start_w),
    .ftw_i         (ftw2_reg[PHASE_ACC_WIDTH-1:0]),
    .s_data_i      (dut_data),
    .s_valid_i     (dut_valid),
    .acc_re_o      (acc2_re_w),
    .acc_im_o      (acc2_im_w)
);

//------------------ 帧进度：数满 N 个 → 排空 3 拍 → 快照结果 + DONE ------------------
localparam S_IDLE = 2'd0, S_RUN = 2'd1, S_FLUSH = 2'd2;
reg  [1:0]                state;
reg  [15:0]               sample_cnt;
reg  [2:0]                flush_cnt;
reg                       done_reg;
reg  signed [ACC_WIDTH-1:0] result_re;
reg  signed [ACC_WIDTH-1:0] result_im;
reg  signed [ACC_WIDTH-1:0] result_re2;
reg  signed [ACC_WIDTH-1:0] result_im2;

always @(posedge csi_clk or negedge rsi_reset_n) begin
    if (!rsi_reset_n) begin
        state <= S_IDLE; sample_cnt <= 16'd0; flush_cnt <= 3'd0;
        done_reg <= 1'b0; result_re <= {ACC_WIDTH{1'b0}}; result_im <= {ACC_WIDTH{1'b0}};
        result_re2 <= {ACC_WIDTH{1'b0}}; result_im2 <= {ACC_WIDTH{1'b0}};
    end else begin
        case (state)
            S_IDLE: if (frame_start_w) begin
                        state <= S_RUN; sample_cnt <= 16'd0; done_reg <= 1'b0;
                    end
            S_RUN:  if (frame_start_w) begin             // 帧内重新启动
                        sample_cnt <= 16'd0; done_reg <= 1'b0;
                    end else if (dut_valid) begin
                        if (sample_cnt == n_samples_reg - 16'd1) begin
                            state <= S_FLUSH; flush_cnt <= 3'd3;
                        end
                        sample_cnt <= sample_cnt + 16'd1;
                    end
            S_FLUSH: if(frame_start_w) begin
                        state <= S_RUN; sample_cnt <= 16'd0; done_reg <= 1'b0;
                    end
                    else if (flush_cnt == 3'd0) begin        // 流水线已排空
                        result_re <= acc_re_w;           // 快照，软件随时可读
                        result_im <= acc_im_w;
                        result_re2 <= acc2_re_w;           // 快照，软件随时可读
                        result_im2 <= acc2_im_w;
                        done_reg  <= 1'b1;
                        state     <= S_IDLE;
                    end else flush_cnt <= flush_cnt - 3'd1;
            default: state <= S_IDLE;
        endcase
    end
end

//------------------ MM 读（组合输出） ------------------
always @(*) begin
    case (avs_address)
        4'd1:    avs_readdata = ftw_reg;
        4'd2:    avs_readdata = {16'd0, n_samples_reg};
        4'd4:    avs_readdata = {30'd0, (state != S_IDLE), done_reg};   // STATUS 不变
        4'd5:    avs_readdata = result_re >>> 15;   // RE：算术右移，赋给32位时自动截高位，符号保留
        4'd6:    avs_readdata = result_im >>> 15;   // IM
        4'd7:  avs_readdata = {16'd0, div_reg};       // 分频比回读
        4'd8:  avs_readdata = ftw2_reg;               // FTW2回读
        4'd9:  avs_readdata = result_re2 >>> 15;       // RE2
        4'd10: avs_readdata = result_im2 >>> 15;       // IM2
        default: avs_readdata = 32'd0;
    endcase
end

endmodule
