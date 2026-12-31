`timescale 1ns/1ps
// RTL preproc + mlp against the Python golden vectors, byte and word exact.
module tb_core;
    `include "model_params.vh"
    reg clk = 0; always #5 clk = ~clk;
    reg rst = 1, pre_start = 0, mlp_start = 0;
    reg cvmem [0:65535];
    wire [15:0] cv_addr; reg cv_data;
    always @(posedge clk) cv_data <= cvmem[cv_addr];
    reg [7:0] imgmem [0:783], img_q, expimg [0:783];
    wire img_we; wire [9:0] waddr, raddr; wire [7:0] wdata;
    always @(posedge clk) begin if (img_we) imgmem[waddr] <= wdata; img_q <= imgmem[raddr]; end
    reg [7:0] xmin, xmax, ymin, ymax;
    wire pb, pd, mb, md; wire [3:0] digit; wire signed [31:0] best;
    preproc u_pre (.clk(clk), .rst(rst), .start(pre_start), .xmin(xmin), .xmax(xmax), .ymin(ymin), .ymax(ymax),
        .cv_addr(cv_addr), .cv_data(cv_data), .img_we(img_we), .img_addr(waddr), .img_data(wdata), .busy(pb), .done(pd));
    mlp #(.H(MODEL_H), .K1(MODEL_K1), .W1_FILE("../model/w1.mem"), .W2_FILE("../model/w2.mem"),
          .B1_FILE("../model/b1.mem"), .B2_FILE("../model/b2.mem")) u_mlp (.clk(clk), .rst(rst), .start(mlp_start),
        .img_addr(raddr), .img_data(img_q), .busy(mb), .done(md), .digit(digit), .best_logit(best));
    reg [31:0] explog [0:9];
    reg [8*64-1:0] fn;
    integer k, i, fd, r, errs = 0, x0, x1, y0, y1, d;
    initial begin
        repeat (5) @(posedge clk); rst <= 0;
        fd = $fopen("tv/meta.mem", "r");
        for (k = 0; k < 10; k = k + 1) begin
            r = $fscanf(fd, "%h %h %h %h %h\n", x0, x1, y0, y1, d);
            $sformat(fn, "tv/canvas_%0d.mem", k); $readmemb(fn, cvmem);
            $sformat(fn, "tv/img_%0d.mem", k);    $readmemh(fn, expimg);
            $sformat(fn, "tv/logit_%0d.mem", k);  $readmemh(fn, explog);
            xmin = x0; xmax = x1; ymin = y0; ymax = y1;
            @(posedge clk); pre_start <= 1; @(posedge clk); pre_start <= 0; @(posedge pd); @(posedge clk);
            for (i = 0; i < 784; i = i + 1) if (imgmem[i] !== expimg[i]) errs = errs + 1;
            @(posedge clk); mlp_start <= 1; @(posedge clk); mlp_start <= 0; @(posedge md); @(posedge clk);
            for (i = 0; i < 10; i = i + 1) if (u_mlp.logit_mem[i] !== $signed(explog[i])) errs = errs + 1;
            if (digit !== d) errs = errs + 1;
        end
        if (errs == 0) $display("TB_CORE PASS: 10 vectors, image bytes, logits and digit bit-exact");
        else $display("TB_CORE FAIL: %0d mismatches", errs);
        $finish;
    end
endmodule
