`timescale 1ns/1ps
// Measures how long the screen driver needs per rectangle at the REAL SPI speed (DIV = 4, 12.5 MHz).
// Only the millisecond delays of the start-up are shortened (MS_CYC) so that the run is quick.
module tb_tft_timing;
    reg clk = 0; always #5 clk = ~clk;
    reg rst = 1, req = 0; reg [8:0] x0 = 0, x1 = 0, y0 = 0, y1 = 0; reg [7:0] g = 8'hFF;
    wire ready, init_done, cs, dc, rstn, sck, mosi;
    tft_ili9488 #(.DIV(4), .MS_CYC(10)) u (.clk(clk), .rst(rst), .req_valid(req), .ready(ready), .rx0(x0), .rx1(x1), .ry0(y0), .ry1(y1),
        .rgray(g), .init_done(init_done), .tft_cs(cs), .tft_dc(dc), .tft_rst(rstn), .tft_sck(sck), .tft_mosi(mosi));
    integer n, t0, nb, w, h, k;
    task paint(input integer ww, input integer hh);
        begin
            @(posedge clk); x1 <= ww - 1; y1 <= hh - 1; req <= 1;
            @(posedge clk); while (!(req && ready)) @(posedge clk);
            t0 = $time; req <= 0; @(posedge clk); @(posedge ready);
            nb = 11 + ww * hh * 3;
            $display("rect %3d x %3d : %6d bytes, %8d ticks, %6.2f ticks per byte", ww, hh, nb, ($time - t0) / 10, ($time - t0) / 10.0 / nb);
        end
    endtask
    initial begin
        repeat (5) @(posedge clk); rst <= 0;
        @(posedge init_done); repeat (4) @(posedge clk);
        paint(1, 1); paint(10, 10); paint(24, 24); paint(256, 256);
        $finish;
    end
endmodule
