`timescale 1ns/1ps
// Whole design with behavioural XPT2046 and ILI9488 models. Timing parameters are shrunk.
module tb_scen;
    reg clk = 0; always #5 clk = ~clk;
    reg btnC = 0, btnU = 0;
    reg t_do = 0, t_irq = 1;
    wire [15:0] led; wire [6:0] seg; wire dp; wire [3:0] an;
    wire tft_cs, tft_rst, tft_dc, tft_mosi, tft_sck, t_clk, t_cs, t_din;
    top #(.TFT_DIV(1), .MS_CYC(20), .TOUCH_DIV(4), .POLL_CYC(200), .IDLE_CYC(60000), .DB_CYC(16),
          .W1_FILE("../model/w1.mem"), .W2_FILE("../model/w2.mem"), .B1_FILE("../model/b1.mem"), .B2_FILE("../model/b2.mem"))
        dut (.clk(clk), .btnC(btnC), .btnU(btnU), .sw(16'd0), .led(led), .seg(seg), .dp(dp), .an(an),
             .tft_cs(tft_cs), .tft_rst(tft_rst), .tft_dc(tft_dc), .tft_mosi(tft_mosi), .tft_sck(tft_sck),
             .t_clk(t_clk), .t_cs(t_cs), .t_din(t_din), .t_do(t_do), .t_irq(t_irq));

    // ---- touch controller model ----
    integer fx = 0, fy = 0, nb = 0;
    reg [7:0] cmd; reg [15:0] word;
    wire [11:0] rawx = 300 + ((2*fx+1)*3500)/640;
    wire [11:0] rawy = 300 + ((2*fy+1)*3500)/960;
    always @(negedge t_cs) nb = 0;
    always @(posedge t_clk) if (!t_cs) begin
        if (nb < 8) cmd = {cmd[6:0], t_din};
        nb = nb + 1;
        if (nb == 8) word = {1'b0, (cmd == 8'hD0) ? rawx : (cmd == 8'h90) ? rawy : 12'd0, 3'b0};
    end
    always @(negedge t_clk) if (!t_cs && nb >= 8 && nb < 24) t_do = word[23-nb];

    // ---- LCD model ----
    reg [7:0] fb [0:320*480-1];
    reg [9:0] initexp [0:63];
    reg [7:0] sh, lc, p0; integer bc = 0, pi = 0, sub = 0, nbyte = 0, initerr = 0, grayerr = 0;
    integer xs, xe, ys, ye, cx, cy;
    always @(posedge tft_cs) bc = 0;
    always @(posedge tft_sck) if (!tft_cs) begin
        sh = {sh[6:0], tft_mosi}; bc = bc + 1;
        if (bc == 8) begin
            bc = 0;
            if (nbyte < 64 && (tft_dc !== initexp[nbyte][8] || sh !== initexp[nbyte][7:0])) initerr = initerr + 1;
            nbyte = nbyte + 1;
            if (!tft_dc) begin lc = sh; pi = 0; sub = 0; if (lc == 8'h2C) begin cx = xs; cy = ys; end end
            else if (lc == 8'h2A) begin if (pi < 2) xs = {xs[7:0], sh}; else xe = {xe[7:0], sh}; pi = pi + 1; end
            else if (lc == 8'h2B) begin if (pi < 2) ys = {ys[7:0], sh}; else ye = {ye[7:0], sh}; pi = pi + 1; end
            else if (lc == 8'h2C) begin
                if (sub == 0) p0 = sh; else if (sh !== p0) grayerr = grayerr + 1;
                if (sub < 2) sub = sub + 1;
                else begin
                    sub = 0; fb[cy*320+cx] = sh;
                    if (cx != xe) cx = cx + 1; else begin cx = xs; cy = cy + 1; end
                end
            end
        end
    end

    integer errs = 0, right = 0, total = 0, fd, ofd, r, op, a, b, x, y, ink, nz;
    reg [8*64-1:0] fn;

    task check_canvas(input integer want_blank);
        integer bad;
        begin
            bad = 0;
            for (y = 0; y < 256; y = y + 1) for (x = 0; x < 256; x = x + 1) begin
                if (fb[(y+40)*320 + x+32] !== (dut.cv_ram[y*256+x] ? 8'hFF : 8'h00)) bad = bad + 1;
                if (want_blank && dut.cv_ram[y*256+x] !== 1'b0) bad = bad + 1;
            end
            if (bad) begin errs = errs + 1; $display("  canvas/screen mismatch: %0d pixels", bad); end
        end
    endtask
    task wait_idle; begin
        while (!(dut.st == 4'd5 && dut.tft_ready && !dut.clear_req && !dut.tft_req)) repeat (1000) @(posedge clk);
    end endtask

    integer t_lift = 0;
    always @(posedge t_irq) t_lift = $time;
    always @(posedge dut.result_valid) begin #1; $display("  result %0d appeared %0d clock ticks after the last lift", dut.result, ($time - t_lift) / 10); end
    initial begin
        $readmemh("tft_init_expected.mem", initexp);
        repeat (100) @(posedge clk);
        wait_idle;
        if (fb[0] !== 8'h40 || fb[400*320+160] !== 8'hA0 || fb[479*320+319] !== 8'h40) errs = errs + 1;
        check_canvas(1);
        $display("boot done: %0d init-byte errors", initerr);
        if (!$value$plusargs("strokes=%s", fn)) fn = "strokes.mem"; fd = $fopen(fn, "r");
        while ($fscanf(fd, "%d %d %d\n", op, a, b) == 3) begin
            if (op == 1) begin fx = a; fy = b; t_irq = 0; repeat (35000) @(posedge clk); end
            else if (op == 0) begin t_irq = 1; repeat (5000) @(posedge clk); end
            else begin
                r = 0;
                while (!dut.result_valid && r < 1000) begin repeat (1000) @(posedge clk); r = r + 1; end
                if (!dut.result_valid) begin errs = errs + 1; $display("  no result for digit %0d", a); end
                total = total + 1; if (dut.result == a) right = right + 1;
                $display("drew %0d -> FPGA says %0d  (bbox x %0d..%0d y %0d..%0d)", a, dut.result,
                         dut.xmin, dut.xmax, dut.ymin, dut.ymax);
                check_canvas(0);
                $sformat(fn, "out_%0d.txt", a); ofd = $fopen(fn, "w");
                for (x = 0; x < 10; x = x + 1) $fwrite(ofd, "%0d ", $signed(dut.u_mlp.logit_mem[x]));
                $fwrite(ofd, "\n");
                for (x = 0; x < 65536; x = x + 1) $fwrite(ofd, "%b", dut.cv_ram[x]);
                $fclose(ofd);
                // clear: alternate between the board button and the on-screen button
                if (a % 2 == 0) begin btnU = 1; repeat (200) @(posedge clk); btnU = 0; end
                else begin fx = 160; fy = 400; t_irq = 0; repeat (6000) @(posedge clk); t_irq = 1; end
                repeat (5000) @(posedge clk); wait_idle; check_canvas(1);
                if (dut.result_valid) errs = errs + 1;
            end
        end
        errs = errs + initerr + grayerr;
        $display("TB_TOP %s: %0d errors, %0d/%0d digits recognised", errs ? "FAIL" : "PASS", errs, right, total);
        $finish;
    end
endmodule
