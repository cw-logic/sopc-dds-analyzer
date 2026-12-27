module uart_rx_channel #(
    parameter CLK_FREQ_HZ = 50_000_000,     // 系统时钟频率（透传给引擎算波特率分频）
    parameter BAUD_RATE   = 115200,         // UART 波特率
    parameter FIFO_DEPTH  = 64              // 接收 FIFO 深度（字节数，2 的幂）
)(
    input  wire clk,
    input  wire rst_n,
    input  wire uart_rxd,
    input  wire rx_rd_en,
    output wire [7:0] rx_data_out,
    output wire rx_empty,
    output wire rx_full,            //缓冲已满，此时再收到的字节会触发溢出
    output wire [$clog2(FIFO_DEPTH):0] rx_fill_count,   // 已接收、还没被读走的字节数
    output wire rx_frame_error,
    output reg  rx_overrun_flag,        //溢出标志
    input  wire rx_overrun_clear // 上层拉高 1 拍清除溢出标志
);

// 内部信号
wire [7:0] engine_rx_data;  // 引擎收满的一个字节
wire       engine_rx_done;  // 引擎"收满一字节"完成脉冲
wire       engine_rx_error; // 引擎"帧错误"脉冲（停止位不是高电平）

// 模块实例化
//uart_rxd
uart_rx #(
    .CLK_FREQ_HZ (CLK_FREQ_HZ),
    .BAUD_RATE   (BAUD_RATE)
) u_uart_rx (
    .clk      (clk),
    .rst_n    (rst_n),
    .uart_rxd (uart_rxd),
    .rx_data  (engine_rx_data),
    .rx_error (engine_rx_error),
    .rx_done  (engine_rx_done)
);

wire byte_arrived = engine_rx_done && !engine_rx_error; // 一个"有效字节"到达
wire rx_push      = byte_arrived && !rx_full;           // 有地方放才真正入队

// 溢出标志，软件清零
always @(posedge clk or negedge rst_n) begin
    if (!rst_n)
        rx_overrun_flag <= 1'b0;                        // 复位清零
    else if (rx_overrun_clear)
        rx_overrun_flag <= 1'b0;                        // 上层读后清零
    else if (byte_arrived && rx_full)
        rx_overrun_flag <= 1'b1;                        // 满时又来新字节：丢弃 + 置标志
end

assign rx_frame_error = engine_rx_error;    // 帧错误脉冲透传给上层

// 接收fifo实例化
sync_fifo_fwft #(
    .DATA_WIDTH (8),
    .FIFO_DEPTH (FIFO_DEPTH)
) u_rx_fifo (
    .clk          (clk),
    .rst_n        (rst_n),
    .wr_en        (rx_push),         // 写口只交给引擎侧（自动入队）
    .wr_data      (engine_rx_data),
    .full         (rx_full),
    .almost_full  (),
    .rd_en        (rx_rd_en),        // 读口开放给上层
    .rd_data      (rx_data_out),
    .empty        (rx_empty),
    .almost_empty (),
    .fill_count   (rx_fill_count)
);

endmodule