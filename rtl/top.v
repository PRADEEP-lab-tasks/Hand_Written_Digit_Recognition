`timescale 1ns/1ps
// Draw a digit on the touch screen; it is classified 0.7 s after you lift the pen.
// Basys 3: btnC = reset, btnU = clear, sw0/sw1 = show raw touch X/Y, sw15/14/13 = swap XY / flip X / flip Y.
module top #(
    // ---- touch calibration (set from the sw0 / sw1 readings, see README) ----
    parameter integer X_MIN = 300, X_MAX = 3800, Y_MIN = 300, Y_MAX = 3800,
    parameter [0:0]   SWAP_XY = 0, FLIP_X = 0, FLIP_Y = 0,
    // ---- timing (the testbench shrinks these) ----
    parameter integer TFT_DIV = 4, MS_CYC = 100000, TOUCH_DIV = 50, POLL_CYC = 100000,
    parameter integer IDLE_CYC = 70000000, DB_CYC = 1000000,
    parameter W1_FILE = "w1.mem", W2_FILE = "w2.mem", B1_FILE = "b1.mem", B2_FILE = "b2.mem"
) (
    input  wire        clk,               // 100 MHz
    input  wire        btnC, btnU,
    input  wire [15:0] sw,
    output wire [15:0] led,
    output wire [6:0]  seg,
    output wire        dp,
    output wire [3:0]  an,
    output wire        tft_cs, tft_rst, tft_dc, tft_mosi, tft_sck,
    output wire        t_clk, t_cs, t_din,
    input  wire        t_do, t_irq
);
    `include "model_params.vh"
    localparam integer BRUSH = 24, HALF = BRUSH/2;
    localparam [8:0] CV_X0 = 32, CV_Y0 = 40, BTN_Y0 = 360, BTN_Y1 = 439;
    localparam [7:0] GRAY_BG = 8'h40, GRAY_BTN = 8'hA0, GRAY_CV = 8'h00, GRAY_INK = 8'hFF;

    // ---------------------------------------------------------------- reset and buttons
    reg [3:0] por = 0;
    reg [1:0] rs = 0, us = 0, s0 = 0, s1 = 0;
    reg [2:0] cfg_a = 0, cfg_b = 0;                       // bit order: {sw15, sw14, sw13} synchronisers
    always @(posedge clk) begin
        if (por != 4'hF) por <= por + 1;
        rs <= {rs[0], btnC}; us <= {us[0], btnU}; s0 <= {s0[0], sw[0]}; s1 <= {s1[0], sw[1]};
        cfg_a <= sw[15:13]; cfg_b <= cfg_a;
    end
    wire rst = (por != 4'hF) || rs[1];
    reg        u_state = 0, u_press = 0;
    reg [31:0] u_cnt = 0;
    always @(posedge clk) begin
        u_press <= 0;
        if (us[1] == u_state) u_cnt <= 0;
        else if (u_cnt == DB_CYC-1) begin u_state <= us[1]; u_press <= us[1]; u_cnt <= 0; end
        else u_cnt <= u_cnt + 1;
    end

    // ---------------------------------------------------------------- touch and screen mapping
    wire        pt_valid, pen_down;
    wire [11:0] raw_x, raw_y;
    xpt2046 #(.DIV(TOUCH_DIV), .POLL_CYC(POLL_CYC)) u_touch (
        .clk(clk), .rst(rst), .t_cs(t_cs), .t_clk(t_clk), .t_din(t_din), .t_do(t_do), .t_irq(t_irq),
        .pt_valid(pt_valid), .raw_x(raw_x), .raw_y(raw_y), .pen_down(pen_down));

    localparam [31:0] SCALE_X = (320 << 16) / (X_MAX - X_MIN);
    localparam [31:0] SCALE_Y = (480 << 16) / (Y_MAX - Y_MIN);
    wire swap = SWAP_XY ^ cfg_b[2], flipx = FLIP_X ^ cfg_b[1], flipy = FLIP_Y ^ cfg_b[0];
    wire [11:0] ux = swap ? raw_y : raw_x;
    wire [11:0] uy = swap ? raw_x : raw_y;
    reg        m1_v, m2_v, scr_v;
    reg [11:0] du, dv;
    reg [31:0] px, py;
    reg [8:0]  scr_x, scr_y;
    wire [8:0] cl_x = (px[31:16] > 16'd319) ? 9'd319 : px[24:16];
    wire [8:0] cl_y = (py[31:16] > 16'd479) ? 9'd479 : py[24:16];
    always @(posedge clk) begin
        m1_v <= pt_valid;
        du <= (ux > X_MIN) ? ux - X_MIN : 12'd0;
        dv <= (uy > Y_MIN) ? uy - Y_MIN : 12'd0;
        m2_v <= m1_v;
        px <= du * SCALE_X;
        py <= dv * SCALE_Y;
        scr_v <= m2_v;
        scr_x <= flipx ? 9'd319 - cl_x : cl_x;
        scr_y <= flipy ? 9'd479 - cl_y : cl_y;
    end
    wire in_cx  = scr_x >= CV_X0 && scr_x < CV_X0 + 9'd256;
    wire in_cv  = in_cx && scr_y >= CV_Y0 && scr_y < CV_Y0 + 9'd256;
    wire in_btn = in_cx && scr_y >= BTN_Y0 && scr_y <= BTN_Y1;
    wire [8:0] rel_x = scr_x - CV_X0, rel_y = scr_y - CV_Y0;

    // ---------------------------------------------------------------- memories
    reg        cv_ram [0:65535];
    reg        cv_we, cv_wdata, cv_q;
    reg [15:0] cv_waddr;
    wire [15:0] cv_raddr;
    always @(posedge clk) begin
        if (cv_we) cv_ram[cv_waddr] <= cv_wdata;
        cv_q <= cv_ram[cv_raddr];
    end
    reg [7:0] img_ram [0:783];
    wire       img_we;
    wire [9:0] img_waddr, img_raddr;
    wire [7:0] img_wdata;
    reg  [7:0] img_q;
    always @(posedge clk) begin
        if (img_we) img_ram[img_waddr] <= img_wdata;
        img_q <= img_ram[img_raddr];
    end

    // ---------------------------------------------------------------- display
    reg        tft_req;
    wire       tft_ready, init_done;
    reg [8:0]  rx0, rx1, ry0, ry1;
    reg [7:0]  rgray;
    tft_ili9488 #(.DIV(TFT_DIV), .MS_CYC(MS_CYC)) u_tft (
        .clk(clk), .rst(rst), .req_valid(tft_req), .ready(tft_ready),
        .rx0(rx0), .rx1(rx1), .ry0(ry0), .ry1(ry1), .rgray(rgray), .init_done(init_done),
        .tft_cs(tft_cs), .tft_dc(tft_dc), .tft_rst(tft_rst), .tft_sck(tft_sck), .tft_mosi(tft_mosi));

    // ---------------------------------------------------------------- preprocessing and network
    reg        pre_start, mlp_start;
    reg [7:0]  xmin, xmax, ymin, ymax;
    wire       pre_busy, pre_done, mlp_busy, mlp_done;
    wire [3:0] digit;
    wire signed [31:0] best;
    preproc u_pre (.clk(clk), .rst(rst), .start(pre_start), .xmin(xmin), .xmax(xmax), .ymin(ymin), .ymax(ymax),
        .cv_addr(cv_raddr), .cv_data(cv_q), .img_we(img_we), .img_addr(img_waddr), .img_data(img_wdata),
        .busy(pre_busy), .done(pre_done));
    mlp #(.H(MODEL_H), .K1(MODEL_K1), .W1_FILE(W1_FILE), .W2_FILE(W2_FILE), .B1_FILE(B1_FILE), .B2_FILE(B2_FILE))
        u_mlp (.clk(clk), .rst(rst), .start(mlp_start), .img_addr(img_raddr), .img_data(img_q),
        .busy(mlp_busy), .done(mlp_done), .digit(digit), .best_logit(best));

    // ---------------------------------------------------------------- control
    localparam [3:0] A_BOOT=0, A_BG=1, A_BTN=2, A_CLR=3, A_CLRW=4, A_IDLE=5, A_STAMP=6, A_DRAW=7,
                     A_PRE=8, A_MLP=9, A_REQ=10;
    reg [3:0]  st, ret;
    reg        pend, clear_req, armed, dirty, have_ink, result_valid;
    reg [7:0]  pcx, pcy, wx, wy, bx0, bx1, by0, by1;
    reg [3:0]  result;
    reg [31:0] idle_cnt;

    // stamp box around the pending point: [c-12, c+11], clipped to the canvas
    wire [7:0] s_x0 = (pcx > HALF) ? pcx - HALF : 8'd0;
    wire [7:0] s_y0 = (pcy > HALF) ? pcy - HALF : 8'd0;
    wire [7:0] s_x1 = (pcx > 255 - (BRUSH-HALF-1)) ? 8'd255 : pcx + (BRUSH-HALF-1);
    wire [7:0] s_y1 = (pcy > 255 - (BRUSH-HALF-1)) ? 8'd255 : pcy + (BRUSH-HALF-1);

    always @(posedge clk) begin
        cv_we <= 0; pre_start <= 0; mlp_start <= 0;
        if (rst) begin
            st <= A_BOOT; tft_req <= 0; pend <= 0; clear_req <= 0; armed <= 0;
            dirty <= 0; have_ink <= 0; result_valid <= 0; idle_cnt <= 0;
        end else begin
            case (st)
                A_BOOT: if (init_done) st <= A_BG;
                A_BG: begin rx0 <= 0; rx1 <= 319; ry0 <= 0; ry1 <= 479; rgray <= GRAY_BG;
                            ret <= A_BTN; st <= A_REQ; end
                A_BTN: begin rx0 <= CV_X0; rx1 <= CV_X0 + 9'd255; ry0 <= BTN_Y0; ry1 <= BTN_Y1; rgray <= GRAY_BTN;
                             ret <= A_CLR; st <= A_REQ; end
                A_CLR: begin                                   // black canvas on screen, then wipe the RAM
                    rx0 <= CV_X0; rx1 <= CV_X0 + 9'd255; ry0 <= CV_Y0; ry1 <= CV_Y0 + 9'd255; rgray <= GRAY_CV;
                    pend <= 0; clear_req <= 0; dirty <= 0; have_ink <= 0; result_valid <= 0;
                    wx <= 0; wy <= 0; ret <= A_CLRW; st <= A_REQ;
                end
                A_CLRW: begin
                    cv_we <= 1; cv_wdata <= 0; cv_waddr <= {wy, wx};
                    wx <= wx + 1;
                    if (&wx) begin wy <= wy + 1; if (&wy) begin pend <= 0; st <= A_IDLE; end end
                end
                A_IDLE: begin
                    if (clear_req) st <= A_CLR;
                    else if (pend) begin
                        pend <= 0;
                        bx0 <= s_x0; bx1 <= s_x1; by0 <= s_y0; by1 <= s_y1; wx <= s_x0; wy <= s_y0;
                        st <= A_STAMP;
                    end else if (dirty && !pen_down && idle_cnt == IDLE_CYC) begin
                        dirty <= 0; pre_start <= 1; st <= A_PRE;
                    end
                end
                A_STAMP: begin
                    cv_we <= 1; cv_wdata <= 1; cv_waddr <= {wy, wx};
                    if (wx != bx1) wx <= wx + 1;
                    else begin
                        wx <= bx0;
                        if (wy != by1) wy <= wy + 1;
                        else begin
                            if (!have_ink || bx0 < xmin) xmin <= bx0;
                            if (!have_ink || bx1 > xmax) xmax <= bx1;
                            if (!have_ink || by0 < ymin) ymin <= by0;
                            if (!have_ink || by1 > ymax) ymax <= by1;
                            have_ink <= 1; dirty <= 1; result_valid <= 0;
                            st <= A_DRAW;
                        end
                    end
                end
                A_DRAW: begin
                    rx0 <= CV_X0 + bx0; rx1 <= CV_X0 + bx1; ry0 <= CV_Y0 + by0; ry1 <= CV_Y0 + by1;
                    rgray <= GRAY_INK; ret <= A_IDLE; st <= A_REQ;
                end
                A_PRE: if (pre_done) begin mlp_start <= 1; st <= A_MLP; end
                A_MLP: if (mlp_done) begin result <= digit; result_valid <= 1; st <= A_IDLE; end
                A_REQ: if (tft_req && tft_ready) begin tft_req <= 0; st <= ret; end else tft_req <= 1;
                default: st <= A_BOOT;
            endcase

            // newest point wins; only the first point of a touch may press the on-screen button
            if (scr_v) begin
                armed <= 0;
                if (in_cv) begin pend <= 1; pcx <= rel_x[7:0]; pcy <= rel_y[7:0]; end
                if (in_btn && armed) clear_req <= 1;
            end else if (!pen_down) armed <= 1;
            if (u_press) clear_req <= 1;

            if (pen_down || pend || st != A_IDLE) idle_cnt <= 0;
            else if (idle_cnt != IDLE_CYC) idle_cnt <= idle_cnt + 1;
        end
    end

    // ---------------------------------------------------------------- outputs
    wire show_raw = s0[1] | s1[1];
    seg7 u_seg (.clk(clk),
        .value(show_raw ? {4'd0, s0[1] ? raw_x : raw_y} : {12'd0, result}),
        .en(show_raw ? 4'b0111 : 4'b0001),
        .dash(!show_raw && !result_valid), .seg(seg), .an(an));
    assign dp = 1'b1;
    assign led[0] = init_done;
    assign led[1] = pen_down;
    assign led[2] = (st == A_PRE) || (st == A_MLP);
    assign led[3] = result_valid;
    assign led[5:4] = 2'b00;
    assign led[15:6] = result_valid ? (10'd1 << result) : 10'd0;
endmodule
