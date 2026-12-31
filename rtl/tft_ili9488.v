`timescale 1ns/1ps
// Minimal write-only SPI driver for a 320x480 ILI9488. One operation: fill a rectangle with a gray level.
// 18-bit colour (3 bytes per pixel). Init table taken from Bodmer/TFT_eSPI ILI9488_Init.h.
// Handshake: a request is accepted in the cycle where req_valid && ready.
module tft_ili9488 #(parameter integer DIV = 4, parameter integer MS_CYC = 100000) (
    input  wire       clk, rst,
    input  wire       req_valid,
    output wire       ready,
    input  wire [8:0] rx0, rx1, ry0, ry1,     // inclusive
    input  wire [7:0] rgray,
    output reg        init_done,
    output reg        tft_cs, tft_dc, tft_rst,
    output wire       tft_sck, tft_mosi
);
    localparam integer CSD = 8;

    function [9:0] irom(input [6:0] a);     // {type, value}: 0 cmd, 1 data, 2 delay ms, 3 end
        case (a)
            7'd0: irom = {2'd0, 8'hE0};
            7'd1: irom = {2'd1, 8'h00};
            7'd2: irom = {2'd1, 8'h03};
            7'd3: irom = {2'd1, 8'h09};
            7'd4: irom = {2'd1, 8'h08};
            7'd5: irom = {2'd1, 8'h16};
            7'd6: irom = {2'd1, 8'h0A};
            7'd7: irom = {2'd1, 8'h3F};
            7'd8: irom = {2'd1, 8'h78};
            7'd9: irom = {2'd1, 8'h4C};
            7'd10: irom = {2'd1, 8'h09};
            7'd11: irom = {2'd1, 8'h0A};
            7'd12: irom = {2'd1, 8'h08};
            7'd13: irom = {2'd1, 8'h16};
            7'd14: irom = {2'd1, 8'h1A};
            7'd15: irom = {2'd1, 8'h0F};
            7'd16: irom = {2'd0, 8'hE1};
            7'd17: irom = {2'd1, 8'h00};
            7'd18: irom = {2'd1, 8'h16};
            7'd19: irom = {2'd1, 8'h19};
            7'd20: irom = {2'd1, 8'h03};
            7'd21: irom = {2'd1, 8'h0F};
            7'd22: irom = {2'd1, 8'h05};
            7'd23: irom = {2'd1, 8'h32};
            7'd24: irom = {2'd1, 8'h45};
            7'd25: irom = {2'd1, 8'h46};
            7'd26: irom = {2'd1, 8'h04};
            7'd27: irom = {2'd1, 8'h0E};
            7'd28: irom = {2'd1, 8'h0D};
            7'd29: irom = {2'd1, 8'h35};
            7'd30: irom = {2'd1, 8'h37};
            7'd31: irom = {2'd1, 8'h0F};
            7'd32: irom = {2'd0, 8'hC0};
            7'd33: irom = {2'd1, 8'h17};
            7'd34: irom = {2'd1, 8'h15};
            7'd35: irom = {2'd0, 8'hC1};
            7'd36: irom = {2'd1, 8'h41};
            7'd37: irom = {2'd0, 8'hC5};
            7'd38: irom = {2'd1, 8'h00};
            7'd39: irom = {2'd1, 8'h12};
            7'd40: irom = {2'd1, 8'h80};
            7'd41: irom = {2'd0, 8'h36};
            7'd42: irom = {2'd1, 8'h48};
            7'd43: irom = {2'd0, 8'h3A};
            7'd44: irom = {2'd1, 8'h66};
            7'd45: irom = {2'd0, 8'hB0};
            7'd46: irom = {2'd1, 8'h00};
            7'd47: irom = {2'd0, 8'hB1};
            7'd48: irom = {2'd1, 8'hA0};
            7'd49: irom = {2'd0, 8'hB4};
            7'd50: irom = {2'd1, 8'h02};
            7'd51: irom = {2'd0, 8'hB6};
            7'd52: irom = {2'd1, 8'h02};
            7'd53: irom = {2'd1, 8'h02};
            7'd54: irom = {2'd1, 8'h3B};
            7'd55: irom = {2'd0, 8'hB7};
            7'd56: irom = {2'd1, 8'hC6};
            7'd57: irom = {2'd0, 8'hF7};
            7'd58: irom = {2'd1, 8'hA9};
            7'd59: irom = {2'd1, 8'h51};
            7'd60: irom = {2'd1, 8'h2C};
            7'd61: irom = {2'd1, 8'h82};
            7'd62: irom = {2'd0, 8'h11};
            7'd63: irom = {2'd2, 8'h78};
            7'd64: irom = {2'd0, 8'h29};
            7'd65: irom = {2'd2, 8'h19};
            default: irom = {2'd3, 8'h00};
        endcase
    endfunction

    localparam [3:0] S_RSTLO=0, S_RSTHI=1, S_FETCH=2, S_CSUP=3, S_CSDN=4, S_SEND=5, S_WAIT=6,
                     S_DELAY=7, S_IDLE=8, S_PIX=9, S_PIXW=10, S_END=11;
    reg [3:0]  st;
    reg        rect;                 // 0: running init table, 1: running a rectangle
    reg [6:0]  pc;
    reg [31:0] t;
    reg [7:0]  ms;
    reg [8:0]  x0, x1, y0, y1, cx, cy;
    reg [7:0]  gray;
    reg [1:0]  sub;

    reg [9:0] rop;
    always @* begin
        case (pc)
            7'd0:    rop = {2'd0, 8'h2A};
            7'd1:    rop = {2'd1, 7'd0, x0[8]};
            7'd2:    rop = {2'd1, x0[7:0]};
            7'd3:    rop = {2'd1, 7'd0, x1[8]};
            7'd4:    rop = {2'd1, x1[7:0]};
            7'd5:    rop = {2'd0, 8'h2B};
            7'd6:    rop = {2'd1, 7'd0, y0[8]};
            7'd7:    rop = {2'd1, y0[7:0]};
            7'd8:    rop = {2'd1, 7'd0, y1[8]};
            7'd9:    rop = {2'd1, y1[7:0]};
            7'd10:   rop = {2'd0, 8'h2C};
            default: rop = {2'd3, 8'h00};
        endcase
    end
    wire [9:0] op = rect ? rop : irom(pc);

    reg        spi_start;
    reg  [7:0] spi_tx;
    wire [7:0] spi_rx;
    wire       spi_busy, spi_done;
    spi_byte #(.DIV(DIV)) u_spi (.clk(clk), .rst(rst), .start(spi_start), .tx(spi_tx), .rx(spi_rx),
        .busy(spi_busy), .done(spi_done), .sck(tft_sck), .mosi(tft_mosi), .miso(1'b0));

    assign ready = (st == S_IDLE);

    always @(posedge clk) begin
        spi_start <= 0;
        if (rst) begin
            st <= S_RSTLO; t <= 0; pc <= 0; rect <= 0; init_done <= 0;
            tft_cs <= 1; tft_dc <= 0; tft_rst <= 0;
        end else case (st)
            S_RSTLO: if (t == 20*MS_CYC-1) begin t <= 0; tft_rst <= 1; st <= S_RSTHI; end else t <= t + 1;
            S_RSTHI: if (t == 150*MS_CYC-1) begin t <= 0; pc <= 0; st <= S_FETCH; end else t <= t + 1;
            S_FETCH: case (op[9:8])
                2'd0: begin tft_cs <= 1; t <= 0; st <= S_CSUP; end
                2'd1: begin tft_dc <= 1; st <= S_SEND; end
                2'd2: begin tft_cs <= 1; t <= 0; ms <= op[7:0]; st <= S_DELAY; end
                default:
                    if (rect) begin tft_dc <= 1; cx <= x0; cy <= y0; sub <= 0; st <= S_PIX; end
                    else      begin tft_cs <= 1; init_done <= 1; st <= S_IDLE; end
            endcase
            S_CSUP: if (t == CSD-1) begin t <= 0; tft_cs <= 0; tft_dc <= 0; st <= S_CSDN; end else t <= t + 1;
            S_CSDN: if (t == CSD-1) begin t <= 0; st <= S_SEND; end else t <= t + 1;
            S_SEND: begin spi_tx <= op[7:0]; spi_start <= 1; st <= S_WAIT; end
            S_WAIT: if (spi_done) begin pc <= pc + 1; st <= S_FETCH; end
            S_DELAY: if (t == MS_CYC-1) begin
                    t <= 0; ms <= ms - 1;
                    if (ms == 8'd1) begin pc <= pc + 1; st <= S_FETCH; end
                end else t <= t + 1;
            S_IDLE: if (req_valid) begin
                    x0 <= rx0; x1 <= rx1; y0 <= ry0; y1 <= ry1; gray <= rgray;
                    rect <= 1; pc <= 0; st <= S_FETCH;
                end
            S_PIX: begin spi_tx <= gray; spi_start <= 1; st <= S_PIXW; end
            S_PIXW: if (spi_done) begin
                    st <= S_PIX;
                    if (sub != 2'd2) sub <= sub + 1;
                    else begin
                        sub <= 0;
                        if (cx != x1) cx <= cx + 1;
                        else begin
                            cx <= x0;
                            if (cy != y1) cy <= cy + 1; else begin t <= 0; st <= S_END; end
                        end
                    end
                end
            S_END: if (t == CSD-1) begin t <= 0; tft_cs <= 1; st <= S_IDLE; end else t <= t + 1;
            default: st <= S_IDLE;
        endcase
    end
endmodule
