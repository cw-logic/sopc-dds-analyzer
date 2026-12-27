module uart_rx #(
    parameter CLK_FREQ_HZ = 50_000_000,
    parameter BAUD_RATE = 115200
)(  input  wire clk,    
    input  wire rst_n,
    input  wire uart_rxd,
    output reg  [7:0] rx_data,
    output reg  rx_error,
    output reg  rx_done
);

// 参数计算
localparam BAUD_DIV = CLK_FREQ_HZ / BAUD_RATE;
localparam HALF_DIV = BAUD_DIV/2;                   //半比特的时钟数 -- 采样中点

// 状态定义
localparam S_IDLE  = 3'd0;  // 空闲：等待起始位下降沿
localparam S_START = 3'd1;  // 起始位：中点确认，滤除毛刺
localparam S_DATA  = 3'd2;  // 数据位：每比特中点采样 1 次
localparam S_STOP  = 3'd3;  // 停止位：检查是否为高电平

// 内部信号声明
reg [2:0]  state;       // 状态机当前状态
reg [15:0] baud_cnt;    // 比特时间计数器
reg [2:0]  bit_cnt;     // 已接收数据位计数
reg [7:0]  data_buf;    // 接收移位寄存器

// 输入同步
wire uart_rxd_sync;     //uart_rxd同步信号
sig_sync #(
    .SYNC_STAGES(2   ),  //同步器级数，默认为2级
    .RST_VALUE  (1'b1)   //复位期间输出值
)u_sig_sync(
    .clk      (clk  ),
    .rst_n    (rst_n),
    .din_async(uart_rxd),       //异步输入信号
    .dout_sync(uart_rxd_sync)   //同步输出信号
);

// 下降沿检测 -- 检测起始位
wire dummy_edge;
wire start_edge;
edge_detect u_edge_detect (
    .clk              (clk       ), //时钟
    .rst_n            (rst_n     ), //复位信号，低有效
    .sig_in           (uart_rxd_sync), //输入信号
    .pos_edge_detected(dummy_edge), //检测到上升沿
    .neg_edge_detected(start_edge)  //检测到下降沿
);

// 接收状态机
always @(posedge clk or negedge rst_n) begin
  if(!rst_n) begin
    state <= S_IDLE;
    baud_cnt <= 16'd0;
    bit_cnt <= 3'd0;
    data_buf <= 8'd0;
    rx_data <= 8'd0;
    rx_done <= 1'b0;
    rx_error <= 1'b0;
  end else begin
    rx_done <= 1'b0;        //是完成脉冲只维持1拍
    rx_error <= 1'b0;
    case(state)
        S_IDLE: begin
          baud_cnt <= 16'd0;
          if(start_edge) begin
            state<= S_START;
          end
        end
        S_START: begin
          if(baud_cnt == HALF_DIV - 1) begin
            if(uart_rxd_sync == 1'b0) begin   //中点仍是低电平 - 起始位
              baud_cnt <= 16'd0;
              bit_cnt <= 3'd0;
              state <= S_DATA;      //开始接收数据
            end else begin
              baud_cnt <= 16'd0;
              state <= S_IDLE;      //继续等待起始位
            end
          end else begin
            baud_cnt <= baud_cnt + 16'd1;
          end
        end
        S_DATA: begin
          // 从起始位中点再数一整个BAUD_DIV为下一位中点
          if(baud_cnt == BAUD_DIV -1) begin
            baud_cnt <= 16'd0;
            data_buf <= {uart_rxd_sync,data_buf[7:1]};      //从左向右拼接数据
            if(bit_cnt == 3'd7) begin
              state <= S_STOP;
            end else begin
              bit_cnt <= bit_cnt + 3'd1;
            end
          end else begin
            baud_cnt <= baud_cnt + 16'd1;
          end
        end
        S_STOP: begin
          if(baud_cnt == BAUD_DIV-1) begin      //走到停止位中点
            baud_cnt <= 16'd0;
            state <= S_IDLE;
            if(uart_rxd_sync == 1'b1) begin     // 是停止位，数据有效
              rx_data <= data_buf;
              rx_done <= 1'b1;
              rx_error <= 1'b0;
            end else begin
              rx_error <= 1'b1;                 //若为低则无效，丢帧,报错
            end                                
          end else begin
            baud_cnt <= baud_cnt + 16'd1;
          end
        end
        default: begin
          state <= S_IDLE;
        end
    endcase
  end
end

endmodule