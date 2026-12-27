module uart_avalon #(
    parameter CLK_FREQ_HZ = 50_000_000,
    parameter BAUD_RATE   = 115200,    
    parameter FIFO_DEPTH  = 64         
)(
    input  wire clk,
    input  wire rst_n,
    // -- Avalon -MM Slave
    input  wire [2:0] avs_address,        //寄存器映射地址
    input  wire avs_write,
    input  wire [31:0] avs_writedata,       //写入的数据
    input  wire avs_read,
    output reg  [31:0] avs_readdata,        //读到的数据
    // Conduit : 引脚
    output wire uart_txd,
    input  wire uart_rxd
);

// 常量定义 -- 设计寄存器映射
localparam ADDR_TXDATA = 3'd0;       // 写低8位，uart_tx数据
localparam ADDR_RXDATA = 3'd1;       // 读RX_FIFO,uart_rx数据
localparam ADDR_STATUS = 3'd2;       /* 状态信息，bit0 - rx_empty,bit1 - rx_full,
                                    bit2 - tx_full,bit3 - tx_almost_full,bit4 - engine_busy
                                    bit5 - 溢出标志，bit6 - 帧错误标志
                                */
localparam ADDR_CTRL   = 3'd3;       // bit0 - 弹出RX队头，bit1 - 清除溢出标志，bit2 - 清除帧错误标志
localparam ADDR_TXCOUNT = 3'd4;      //TX_FIFO存量
localparam ADDR_RXCOUNT = 3'd5;      //RX_FIFO存量

// 内部信号声明
wire tx_full          ;      
wire tx_almost_full   ;  
wire engine_busy      ;           
wire tx_byte_done     ;      
wire [$clog2(FIFO_DEPTH):0] tx_fill_count;          
wire [$clog2(FIFO_DEPTH):0] rx_fill_count;          
wire [7:0] rx_data_out;            
wire rx_empty         ;       
wire rx_full          ;      
wire rx_frame_error   ;          
wire rx_overrun_flag  ;          

// 写译码
wire wr_txdata = avs_write && (avs_address == ADDR_TXDATA);
wire wr_ctrl = avs_write && (avs_address == ADDR_CTRL);
wire rx_pop        = wr_ctrl && avs_writedata[0];
wire overrun_clear = wr_ctrl && avs_writedata[1];
wire frame_error_clear = wr_ctrl && avs_writedata[2];

// 帧错误标志
reg frame_err_flag;     //上层软件可见
always @(posedge clk or negedge rst_n) begin
    if (!rst_n)                             frame_err_flag <= 1'b0;
    else if (frame_error_clear)   frame_err_flag <= 1'b0;
    else if (rx_frame_error)                frame_err_flag <= 1'b1;
end

// 模块实例化
uart_tx_channel #(
    .CLK_FREQ_HZ (CLK_FREQ_HZ),
    .BAUD_RATE   (BAUD_RATE  ),
    .FIFO_DEPTH  (FIFO_DEPTH )   
)u_uart_tx_channel(
    .clk           (clk           ),
    .rst_n         (rst_n         ),
    .tx_data       (avs_writedata[7:0]),          //待发送的字节
    .tx_wr_en      (wr_txdata     ),  
    .tx_full       (tx_full       ),
    .tx_almost_full(tx_almost_full),
    .tx_fill_count (tx_fill_count ),       //待发的字节存量
    .uart_txd      (uart_txd      ),
    .engine_busy   (engine_busy   ),            //正在发送某个字节
    .tx_byte_done  (tx_byte_done  )        //一个字节发送完成
);

uart_rx_channel #(
    .CLK_FREQ_HZ (CLK_FREQ_HZ),     // 系统时钟频率（透传给引擎算波特率分频）
    .BAUD_RATE   (BAUD_RATE  ),     // UART 波特率
    .FIFO_DEPTH  (FIFO_DEPTH )      // 接收 FIFO 深度（字节数，2 的幂）
)u_uart_rx_channel(
    .clk             (clk             ),
    .rst_n           (rst_n           ),
    .uart_rxd        (uart_rxd        ),
    .rx_rd_en        (rx_pop          ),
    .rx_data_out     (rx_data_out     ),
    .rx_empty        (rx_empty        ),
    .rx_full         (rx_full         ),            //缓冲已满，此时再收到的字节会触发溢出
    .rx_fill_count   (rx_fill_count   ),   // 已接收、还没被读走的字节数
    .rx_frame_error  (rx_frame_error  ),
    .rx_overrun_flag (rx_overrun_flag ),        //溢出标志
    .rx_overrun_clear(overrun_clear    )    // 上层拉高 1 拍清除溢出标志
);

// 读数据
always @(*) begin
  case(avs_address)
    ADDR_RXDATA : avs_readdata = {24'd0,rx_data_out};
    ADDR_STATUS : avs_readdata = {25'd0,frame_err_flag,rx_overrun_flag,engine_busy,tx_almost_full,tx_full,rx_full,rx_empty};
    ADDR_TXCOUNT: avs_readdata = {{(31-$clog2(FIFO_DEPTH)){1'b0}}, tx_fill_count};
    ADDR_RXCOUNT: avs_readdata = {{(31-$clog2(FIFO_DEPTH)){1'b0}}, rx_fill_count};
    default: avs_readdata = 32'd0;
  endcase
end

endmodule