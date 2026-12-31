`timescale 1ns/1ps
// Run ONE canvas through the RTL preproc + mlp and write the results as text for sim/rtl_vs_python.py.
//   one/canvas.mem : 65536 lines of 0/1      one/meta.txt : "xmin xmax ymin ymax" in hex
//   one/rtl_out.txt: 784 image bytes (hex), 10 logits (signed decimal), then the digit
module tb_one;
    `include "model_params.vh"
    reg clk = 0; always #5 clk = ~clk;
    reg rst = 1, pre_start = 0, mlp_start = 0;
    reg cvmem [0:65535];
    wire [15:0] cv_addr; reg cv_data;
    always @(posedge clk) cv_data <= cvmem[cv_addr];
    reg [7:0] imgmem [0:783], img_q;
    wire img_we; wire [9:0] waddr, raddr; wire [7:0] wdata;
    always @(posedge clk) begin if (img_we) imgmem[waddr] <= wdata; img_q <= imgmem[raddr]; end
    reg [7:0] xmin, xmax, ymin, ymax;
    wire pb, pd, mb, md; wire [3:0] digit; wire signed [31:0] best;
    preproc u_pre (.clk(clk), .rst(rst), .start(pre_start), .xmin(xmin), .xmax(xmax), .ymin(ymin), .ymax(ymax),
        .cv_addr(cv_addr), .cv_data(cv_data), .img_we(img_we), .img_addr(waddr), .img_data(wdata), .busy(pb), .done(pd));
    mlp #(.H(MODEL_H), .K1(MODEL_K1), .W1_FILE("../model/w1.mem"), .W2_FILE("../model/w2.mem"),
          .B1_FILE("../model/b1.mem"), .B2_FILE("../model/b2.mem")) u_mlp (.clk(clk), .rst(rst), .start(mlp_start),
        .img_addr(raddr), .img_data(img_q), .busy(mb), .done(md), .digit(digit), .best_logit(best));
    integer i, fd, r, a, b, c, d, t0, t1, t2;
    initial begin
        $readmemb("one/canvas.mem", cvmem);
        fd = $fopen("one/meta.txt", "r"); r = $fscanf(fd, "%h %h %h %h\n", a, b, c, d); $fclose(fd);
        xmin = a; xmax = b; ymin = c; ymax = d;
        repeat (5) @(posedge clk); rst <= 0; repeat (3) @(posedge clk);
        t0 = $time; pre_start <= 1; @(posedge clk); pre_start <= 0; @(posedge pd); t1 = $time; @(posedge clk);
        mlp_start <= 1; @(posedge clk); mlp_start <= 0; @(posedge md); t2 = $time; @(posedge clk);
        fd = $fopen("one/rtl_out.txt", "w");
        for (i = 0; i < 784; i = i + 1) $fwrite(fd, "%0h\n", imgmem[i]);
        for (i = 0; i < 10; i = i + 1) $fwrite(fd, "%0d\n", $signed(u_mlp.logit_mem[i]));
        $fwrite(fd, "%0d\n", digit); $fclose(fd);
        $display("CYCLES %0d %0d", (t1 - t0) / 10, (t2 - t1) / 10);
        $finish;
    end
endmodule
