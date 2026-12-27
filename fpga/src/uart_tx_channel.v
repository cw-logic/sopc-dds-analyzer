module uart_tx_channel #(
    parameter CLK_FREQ_HZ = 50_000_000,
    parameter BAUD_RATE = 115200,
    parameter FIFO_DEPTH = 64
)(
    input  wire clk,
    input  wire rst_n,
    input  wire [7:0] tx_data,          //待发送的字节
    input  wire tx_wr_en,  
    output wire tx_full,
    output wire tx_almost_full,
    output wire [$clog2(FIFO_DEPTH):0] tx_fill_count,       //待发的字节存量
    output wire uart_txd,
    output wire engine_busy,            //正在发送某个字节
    output wire tx_byte_done            //一个字节发送完成
);

// 常量声明区
localparam DATA_WIDTH = 8   ;  
localparam AFULL_MARGIN = 2 ;
localparam AEMPTY_MARGIN = 2;

// 内部信号
wire fifo_empty;
wire [DATA_WIDTH - 1:0] fifo_rd_data;
reg fifo_rd_en;
reg engine_start;
wire engine_done;

// 模块实例化
// FIFO
sync_fifo_fwft #(
    .DATA_WIDTH   (DATA_WIDTH   ),      //数据位宽，每个存储单元存多少位
    .FIFO_DEPTH   (FIFO_DEPTH   ),      //FIFO深度（注意：本设计指针靠自然回绕，只支持2的幂）
    .AFULL_MARGIN (AFULL_MARGIN ),      //将满阈值：剩余空位 <= 它时almost_full 拉高
    .AEMPTY_MARGIN(AEMPTY_MARGIN)       //将空阈值
)u_sync_fifo_fwft(
    .clk         (clk),
    .rst_n       (rst_n),
    .wr_en       (tx_wr_en),          //写使能
    .wr_data     (tx_data),           //要写入的数据
    .full        (tx_full),           //满标志，此时写入会被忽略
    .almost_full (tx_almost_full),    //将满
    .rd_en       (fifo_rd_en),        //读使能
    .rd_data     (fifo_rd_data),     //读取的数据
    .empty       (fifo_empty),       //空标志，此时读无效
    .almost_empty(),                 //将空
    .fill_count  (tx_fill_count)    //当前存量
);

// UART_TXD
uart_tx #(
    .CLK_FREQ_HZ(CLK_FREQ_HZ),      //系统时钟
    .BAUD_RATE  (BAUD_RATE  )       //串口波特率
)u_uart_tx(  
    .clk     (clk),
    .rst_n   (rst_n),
    .tx_data (fifo_rd_data),          //待发送的1字节数据
    .tx_start(engine_start),          //发送启动脉冲
    .uart_txd(uart_txd),              //UART发送引脚
    .tx_busy (engine_busy),           //发送忙标志，发送期间忽略start
    .tx_done (engine_done)            //发送完成脉冲
);

assign tx_byte_done = engine_done;

// 字节泵
wire pump_fire = !fifo_empty && !engine_busy && !engine_start;

always @(posedge clk or negedge rst_n) begin
  if(!rst_n) begin
    fifo_rd_en <= 1'b0;
    engine_start <= 1'b0;
  end else begin
    fifo_rd_en <= pump_fire;
    engine_start <= pump_fire;
  end
end

endmodule