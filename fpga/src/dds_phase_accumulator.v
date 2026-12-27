module dds_phase_accumulator #(
    parameter PHASE_ACC_WIDTH = 32          //相位累加器位宽
)(
    input  wire clk,
    input  wire rst_n,
    input  wire en_i,                       //相位累加器使能
    input  wire phase_clear_i,
    input  wire [PHASE_ACC_WIDTH - 1:0] freq_word_i,    //频率控制字
    input  wire [PHASE_ACC_WIDTH - 1:0] phase_word_i,    //相位控制字
    output wire [PHASE_ACC_WIDTH - 1:0] cur_phase_o     //当前信号相位
);

reg [PHASE_ACC_WIDTH - 1:0] phase_acc_r;    //相位累加器
reg [PHASE_ACC_WIDTH - 1:0] phase_sum_r;    //叠加相位偏移后的相位

// 相位累加
always @(posedge clk or negedge rst_n) begin
  if(!rst_n) begin
    phase_acc_r <= {PHASE_ACC_WIDTH{1'b0}};
  end else if(phase_clear_i) begin
    phase_acc_r <= {PHASE_ACC_WIDTH{1'b0}};
  end else if(en_i) begin
    phase_acc_r <= phase_acc_r + freq_word_i;
  end else begin
    phase_acc_r <= phase_acc_r;
  end
end

// 叠加初相位
always @(posedge clk or negedge rst_n) begin
  if(!rst_n) begin
    phase_sum_r <= {PHASE_ACC_WIDTH{1'b0}};
  end else begin
    phase_sum_r <= phase_acc_r + phase_word_i;
  end
end

assign cur_phase_o = phase_sum_r;

endmodule