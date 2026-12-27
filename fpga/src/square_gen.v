module square_gen #(
    parameter CLK_FREQ_HZ = 50_000_000  //系统时钟频率
)(
    input wire clk,
    input wire rst_n,
    input wire [31:0] freq_hz_i,        //目标方波频率
    input wire en_i,                    //输出使能
    output wire square_o
);

wire [31:0] half_period_cnt = (freq_hz_i == 32'd0) ? 32'd0 : (CLK_FREQ_HZ / (2*freq_hz_i));     //综合成大除法器

reg [31:0] cnt_r;
reg sq_r;

// 生成逻辑
always @(posedge clk or negedge rst_n) begin
  if(!rst_n) begin
    cnt_r <= 32'd0;
    sq_r <= 1'b0;
  end else if(!en_i || half_period_cnt == 32'd0) begin
    cnt_r <= 32'd0;
    sq_r <= 1'b0;
  end else if(cnt_r >= half_period_cnt -1'b1) begin
    cnt_r <= 32'd0;
    sq_r <= ~sq_r;
  end else begin
    cnt_r <= cnt_r + 1'b1;
  end
end

assign square_o = sq_r;

endmodule