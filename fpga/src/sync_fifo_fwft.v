module sync_fifo_fwft #(
    parameter DATA_WIDTH = 8,           //数据位宽，每个存储单元存多少位
    parameter FIFO_DEPTH = 16,          //FIFO深度（注意：本设计指针靠自然回绕，只支持2的幂）
    parameter AFULL_MARGIN = 2,         //将满阈值：剩余空位 <= 它时almost_full 拉高
    parameter AEMPTY_MARGIN = 2         //将空阈值
)(
    input  wire clk,
    input  wire rst_n,
    input  wire wr_en,          //写使能
    input  wire [DATA_WIDTH - 1:0] wr_data, //要写入的数据
    output wire full,           //满标志，此时写入会被忽略
    output wire almost_full,    //将满
    input  wire rd_en,          //读使能
    output wire [DATA_WIDTH - 1:0] rd_data, //读取的数据
    output wire empty,          //空标志，此时读无效
    output wire almost_empty,   //将空
    output wire [$clog2(FIFO_DEPTH):0]  fill_count      //当前存量
);

// 参数计算
localparam PTR_WIDTH = $clog2(FIFO_DEPTH);          //指针位宽

// 存储体与指针
reg [DATA_WIDTH - 1:0] mem[0:FIFO_DEPTH - 1];           //存储数组
reg [PTR_WIDTH - 1:0] wr_ptr;                           //写指针
reg [PTR_WIDTH - 1:0] rd_ptr;                           //读指针
reg [PTR_WIDTH:0] count;        //存量计数器

// 握手信号
wire push = wr_en && !full;
wire pop = rd_en && !empty;

// 写数据
always @(posedge clk) begin
  if(push) begin
    mem[wr_ptr] <= wr_data;     //数据写入缓冲区
  end
end

// 写指针
always @(posedge clk or negedge rst_n) begin
  if(!rst_n) begin
    wr_ptr <= {PTR_WIDTH{1'b0}};
  end else if(push) begin
    wr_ptr <= wr_ptr + 1'b1;
  end
end

// 读指针
always @(posedge clk or negedge rst_n) begin
  if(!rst_n) begin
    rd_ptr <= {PTR_WIDTH{1'b0}};
  end else if(pop) begin        
    rd_ptr <= rd_ptr + 1'b1;
  end
end

// 存量计数
always @(posedge clk or negedge rst_n) begin
  if(!rst_n) begin
    count <= {(PTR_WIDTH+1){1'b0}};
  end else begin
    case({push,pop})
        2'b10: count <= count + 1'b1;       //写入 - 计数+1
        2'b01: count <= count - 1'b1;       //读走 - 计数-1
        default: count <= count;
    endcase
  end
end

// 标志位与队首输出
assign full = (count == FIFO_DEPTH);
assign empty = (count == 0);
assign almost_full = (count >= (FIFO_DEPTH - AFULL_MARGIN));
assign almost_empty = (count <= AEMPTY_MARGIN);
assign rd_data = mem[rd_ptr];       //FWFT核心，队首一直放在出口上
assign fill_count = count;

endmodule
