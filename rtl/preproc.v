`timescale 1ns/1ps
// Bounding box of the ink -> centred square -> 20x20 (4x4 point samples per pixel) -> padded to 28x28.
// Bit-exact with python/hw_model.py : preprocess(). About 7.2k cycles.
module preproc (
    input  wire        clk, rst, start,
    input  wire [7:0]  xmin, xmax, ymin, ymax,
    output reg  [15:0] cv_addr,          // {y, x}; canvas data arrives 1 cycle later
    input  wire        cv_data,
    output reg         img_we,
    output reg  [9:0]  img_addr,
    output reg  [7:0]  img_data,
    output reg         busy, done
);
    localparam [2:0] S_IDLE=0, S_GEO0=1, S_GEO1=2, S_GEO2=3, S_CLR=4, S_RUN=5, S_DRAIN=6;
    reg [2:0] st;
    reg [8:0] w, h, side;
    reg signed [10:0] ox, oy;
    wire [8:0] xgap = side - w, ygap = side - h;

    reg [1:0] ci, cj;
    reg [4:0] cu, cv;
    reg [9:0] clr_cnt;
    reg [3:0] drain;
    wire issuing = (st == S_RUN);
    wire [9:0] pixaddr = ({5'b0, cv} + 10'd4) * 10'd28 + {5'b0, cu} + 10'd4;

    reg        s1_v, s1_first, s1_last, s2_v, s2_first, s2_last;
    reg        s3_v, s3_first, s3_last, s3_inr, s4_v, s4_first, s4_last, s4_inr;
    reg [9:0]  s1_pix, s2_pix, s3_pix, s4_pix, xo, yo;
    reg [16:0] p1x, p1y;
    wire [31:0] mx = {15'd0, p1x} * 32'd26215;
    wire [31:0] my = {15'd0, p1y} * 32'd26215;
    wire signed [10:0] sx = ox + $signed({1'b0, xo});
    wire signed [10:0] sy = oy + $signed({1'b0, yo});
    reg [4:0]  cnt;
    wire [4:0] cnt_n = (s4_first ? 5'd0 : cnt) + {4'd0, cv_data & s4_inr};

    always @(posedge clk) begin
        done <= 0; img_we <= 0;
        if (rst) begin
            st <= S_IDLE; busy <= 0; s1_v <= 0; s2_v <= 0; s3_v <= 0; s4_v <= 0;
        end else begin
            s1_v <= issuing; s1_first <= (ci == 0 && cj == 0); s1_last <= (&ci && &cj); s1_pix <= pixaddr;
            p1x <= {cu, ci, 1'b1} * side;                        // (2t+1)*side
            p1y <= {cv, cj, 1'b1} * side;
            s2_v <= s1_v; s2_first <= s1_first; s2_last <= s1_last; s2_pix <= s1_pix;
            xo <= mx[31:22]; yo <= my[31:22];
            s3_v <= s2_v; s3_first <= s2_first; s3_last <= s2_last; s3_pix <= s2_pix;
            cv_addr <= {sy[7:0], sx[7:0]};
            s3_inr <= (sx[10:8] == 3'd0) && (sy[10:8] == 3'd0);
            s4_v <= s3_v; s4_first <= s3_first; s4_last <= s3_last; s4_pix <= s3_pix; s4_inr <= s3_inr;
            if (s4_v) begin
                cnt <= cnt_n;
                if (s4_last) begin
                    img_we <= 1; img_addr <= s4_pix;
                    img_data <= cnt_n[4] ? 8'hFF : {cnt_n[3:0], 4'h0};
                end
            end

            case (st)
                S_IDLE: if (start) begin busy <= 1; st <= S_GEO0; end
                S_GEO0: begin
                    w <= {1'b0, xmax} - {1'b0, xmin} + 9'd1;
                    h <= {1'b0, ymax} - {1'b0, ymin} + 9'd1;
                    st <= S_GEO1;
                end
                S_GEO1: begin side <= (w > h) ? w : h; st <= S_GEO2; end
                S_GEO2: begin
                    ox <= $signed({3'b0, xmin}) - $signed({3'b0, xgap[8:1]});
                    oy <= $signed({3'b0, ymin}) - $signed({3'b0, ygap[8:1]});
                    clr_cnt <= 0; st <= S_CLR;
                end
                S_CLR: begin
                    img_we <= 1; img_addr <= clr_cnt; img_data <= 0;
                    clr_cnt <= clr_cnt + 1;
                    if (clr_cnt == 10'd783) begin ci <= 0; cj <= 0; cu <= 0; cv <= 0; st <= S_RUN; end
                end
                S_RUN: begin
                    ci <= ci + 1;
                    if (&ci) begin
                        cj <= cj + 1;
                        if (&cj) begin
                            if (cu != 5'd19) cu <= cu + 1;
                            else begin
                                cu <= 0;
                                if (cv != 5'd19) cv <= cv + 1; else begin drain <= 0; st <= S_DRAIN; end
                            end
                        end
                    end
                end
                S_DRAIN: begin
                    drain <= drain + 1;
                    if (drain == 4'd7) begin done <= 1; busy <= 0; st <= S_IDLE; end
                end
                default: st <= S_IDLE;
            endcase
        end
    end
endmodule
