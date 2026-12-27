module adc_parallel_capture #(
    parameter integer ADC_DATA_WIDTH     = 10,  // ADC 位宽(ADA107 的 3PA1030 = 10)
    parameter integer ADC_CLK_INVERT = 1,   // 1=反相时钟(默认,中心对齐) 0=同相(数码乱跳时切换实测)
    parameter integer SYNC_STAGES    = 2,   // 输入寄存级数(吸收走线/芯片输出延迟不确定性)
    parameter integer STARTUP_CYCLES = 32   // 上电屏蔽拍数(>流水线延迟+寄存级数即可, ≤255)
)(
    input  wire                  clk,        // 系统时钟 = 采样节拍源(50MHz)
    input  wire                  rst_n,      // 低有效复位
    // ---- 物理侧: 与 ADA107 排针直连 ----
    input  wire [ADC_DATA_WIDTH-1:0] adc_data_i, // 接 ADC_D9~D0(偏移二进制原始码)
    output wire                  adc_clk_o,  // 接 ADC_CLK: ADC 每个上升沿采一次
    // ---- 流接口侧: 供下游任意 DSP 模块级联(万能插座) ----
    output wire [ADC_DATA_WIDTH-1:0] m_data_o,   // 出: 原始样本(偏移二进制, 未加工)
    output wire                  m_valid_o   // 出: 高=本拍是一个有效新样本
);

    // 采样时钟输出: 反相后 ADC 在 clk 下降沿附近更新数据, FPGA 在上升沿锁存,
    // 两沿错开半周期(10ns)——与 DAC 的"反相时钟"是同一招的镜像应用
    assign adc_clk_o = (ADC_CLK_INVERT != 0) ? ~clk : clk;

    // 输入寄存链: 第一级把板外来的数据"抄进家门", 后续级再留一拍裕量
    reg [ADC_DATA_WIDTH-1:0] capture_pipe [0:SYNC_STAGES-1];   // 寄存链(一组 DFF)
    integer i;                                              // 循环变量(生成硬件用)
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 0; i < SYNC_STAGES; i = i + 1)
                capture_pipe[i] <= {ADC_DATA_WIDTH{1'b0}};      // 复位: 全链清零
        end else begin
            capture_pipe[0] <= adc_data_i;                  // 第一级: 锁存引脚数据
            for (i = 1; i < SYNC_STAGES; i = i + 1)
                capture_pipe[i] <= capture_pipe[i-1];       // 后续级: 逐级向后传
        end
    end

    // 上电屏蔽: ADC 流水线灌满之前的输出是垃圾, 数满拍数后 valid 恒为高
    reg [7:0] startup_cnt;                                  // 屏蔽计数器(参数≤255)
    reg       valid_r;                                      // 有效标志寄存器
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            startup_cnt <= 8'd0;                            // 复位: 重新计数
            valid_r     <= 1'b0;                            // 复位: 输出标记无效
        end else if (startup_cnt < STARTUP_CYCLES) begin
            startup_cnt <= startup_cnt + 8'd1;              // 屏蔽期: 只数数不放行
            valid_r     <= 1'b0;                            // 期间数据一律作废
        end else begin
            valid_r     <= 1'b1;                            // 期满: 此后拍拍有效
        end
    end

    assign m_data_o  = capture_pipe[SYNC_STAGES-1];         // 流数据 = 寄存链末级
    assign m_valid_o = valid_r;                             // 流有效标志

endmodule