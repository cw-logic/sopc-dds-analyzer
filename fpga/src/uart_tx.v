module uart_tx #(
    parameter CLK_FREQ_HZ = 50_000_000, //系统时钟
    parameter BAUD_RATE = 115200        //串口波特率
)(  
    input  wire clk,
    input  wire rst_n,
    input  wire [7:0] tx_data,          //待发送的1字节数据
    input  wire tx_start,               //发送启动脉冲
    output reg  uart_txd,               //UART发送引脚
    output reg  tx_busy,                //发送忙标志，发送期间忽略start
    output reg  tx_done                 //发送完成脉冲
);

// 参数计算
localparam BAUD_DIV = CLK_FREQ_HZ / BAUD_RATE;  //发送1bit需要的时钟数 = 时钟频率 / 波特率

//状态定义
localparam S_IDLE = 3'd0;       //空闲状态： 等待tx_start
localparam S_START = 3'd1;      //起始位状态，输出低电平
localparam S_DATA = 3'd2;       //数据位状态，依次输出8bit数据
localparam S_STOP = 3'd3;       //停止位状态，输出高电平

//内部信号
reg [2:0]   state;
reg [15:0]  baud_cnt;
reg [2:0]   bit_cnt;
reg [7:0]   data_buf;
wire baud_tick = (baud_cnt == BAUD_DIV - 1);    //比特节拍脉冲，计数器数满时拉高1拍

//比特计数器
always @(posedge clk or negedge rst_n) begin
  if(!rst_n) begin
    baud_cnt <= 16'd0;
  end else if(state == S_IDLE) begin
    baud_cnt <= 16'd0;
  end else if(baud_tick) begin
    baud_cnt <= 16'd0;
  end else begin
    baud_cnt <= baud_cnt +16'd1;
  end
end

//发送状态机
always @(posedge clk or negedge rst_n) begin
  if(!rst_n) begin
    state <= S_IDLE;
    bit_cnt <= 3'd0;
    data_buf <= 8'd0;
    uart_txd <= 1'b1;       //空闲时txd高电平
    tx_busy <= 1'b0;
    tx_done <= 1'b0; 
  end else begin
    tx_done <= 1'b0;        //使完成脉冲默认只维持一个时钟周期
    case(state)
        S_IDLE: begin
          uart_txd <= 1'b1; //txd继续保持高电平
          tx_busy <= 1'b0;
          if(tx_start) begin
            data_buf <= tx_data;
            uart_txd <= 1'b0;
            tx_busy <= 1'b1;
            state <= S_START;
          end
        end
        S_START: begin
            if(baud_tick) begin
              uart_txd <= data_buf[0];
              data_buf <= data_buf >> 1;
              bit_cnt <= 3'd0;
              state <= S_DATA;
            end
        end
        S_DATA: begin
          if(baud_tick) begin
            if(bit_cnt == 3'd7) begin   //8位数据发完
              uart_txd <= 1'b1;         //输出停止位
              state <= S_STOP;          //进入停止位状态
            end else begin
              uart_txd <= data_buf[0];
              data_buf <= data_buf >>1;
              bit_cnt <= bit_cnt + 3'd1;
            end
          end          
        end
        S_STOP: begin
          if(baud_tick) begin
            tx_done <= 1'b1;
            state <= S_IDLE;
          end
        end
        default: begin
          state <= S_IDLE;
        end
    endcase
  end
end

endmodule