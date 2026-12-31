`timescale 1ns/1ps
// Cycle-by-cycle trace of the multiply-accumulate pipeline for neuron 0 (picture from tv/img_0.mem).
module trace_mlp;
    `include "model_params.vh"
    reg clk = 0; always #5 clk = ~clk;
    reg rst = 1, start = 0;
    reg [7:0] imgmem [0:783], img_q; wire [9:0] raddr;
    always @(posedge clk) img_q <= imgmem[raddr];
    wire busy, done; wire [3:0] digit; wire signed [31:0] best;
    mlp #(.H(MODEL_H), .K1(MODEL_K1), .W1_FILE("../model/w1.mem"), .W2_FILE("../model/w2.mem"),
          .B1_FILE("../model/b1.mem"), .B2_FILE("../model/b2.mem")) u (.clk(clk), .rst(rst), .start(start),
        .img_addr(raddr), .img_data(img_q), .busy(busy), .done(done), .digit(digit), .best_logit(best));
    integer cyc = 0, win = -1;
    initial if (!$value$plusargs("win=%d", win)) win = -1;
    always @(posedge clk) if (busy || start) begin
        cyc <= cyc + 1;
        if (cyc <= 7 || (win >= 0 && cyc >= win && cyc < win + 8) || (cyc >= 783 && cyc <= 791))
            $display("%4d | st=%0d i=%3d waddr=%3d | pix=%3d w=%4d | v1=%0d v2=%0d prod=%6d acc=%9d | sum=%9d h=%0d",
                     cyc, u.st, u.i_idx, u.w_addr, img_q, u.w1_q, u.v1, u.v2, u.prod, u.acc, u.sum, u.h_new);
    end
    initial begin
        $readmemh("tv/img_0.mem", imgmem);
        repeat (5) @(posedge clk); rst <= 0; repeat (3) @(posedge clk);
        @(negedge clk); start <= 1; @(negedge clk); start <= 0;
        @(posedge done); $finish;
    end
endmodule
