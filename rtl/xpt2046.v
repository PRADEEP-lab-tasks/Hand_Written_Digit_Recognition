`timescale 1ns/1ps
// Polling reader for XPT2046 / HR2046. Reads X,Y,X,Y while the pen is down and emits the average
// only if both pairs agree within TOL counts.
module xpt2046 #(
    parameter integer DIV = 50, POLL_CYC = 100000, TOL = 64, DOWN_N = 2, UP_N = 3
) (
    input  wire        clk, rst,
    output reg         t_cs,
    output wire        t_clk, t_din,
    input  wire        t_do, t_irq,
    output reg         pt_valid,
    output reg  [11:0] raw_x, raw_y,
    output reg         pen_down
);
    reg [1:0] do_s, irq_s;
    always @(posedge clk) begin do_s <= {do_s[0], t_do}; irq_s <= {irq_s[0], t_irq}; end
    wire irq_lo = ~irq_s[1];

    reg        spi_start;
    reg  [7:0] spi_tx;
    wire [7:0] spi_rx;
    wire       spi_busy, spi_done;
    spi_byte #(.DIV(DIV)) u_spi (.clk(clk), .rst(rst), .start(spi_start), .tx(spi_tx), .rx(spi_rx),
        .busy(spi_busy), .done(spi_done), .sck(t_clk), .mosi(t_din), .miso(do_s[1]));

    localparam [3:0] ST_WAIT=0, ST_CHK=1, ST_CSLO=2, ST_B0=3, ST_B0W=4, ST_B1=5, ST_B1W=6,
                     ST_B2=7, ST_B2W=8, ST_CSHI=9, ST_STORE=10, ST_EVAL=11;
    localparam integer CSW = 60;

    reg [3:0]  st;
    reg [31:0] pcnt;
    reg [7:0]  wcnt, hi, lo;
    reg [3:0]  dn_cnt, up_cnt;
    reg [1:0]  rd;
    reg [11:0] x1, y1, x2, y2;

    wire [15:0] word = {hi, lo};
    wire [11:0] val  = word[14:3];
    wire [11:0] dx = (x1 > x2) ? x1 - x2 : x2 - x1;
    wire [11:0] dy = (y1 > y2) ? y1 - y2 : y2 - y1;
    wire [12:0] sx = {1'b0, x1} + {1'b0, x2};
    wire [12:0] sy = {1'b0, y1} + {1'b0, y2};

    always @(posedge clk) begin
        spi_start <= 0; pt_valid <= 0;
        if (rst) begin
            st <= ST_WAIT; t_cs <= 1; pcnt <= 0; pen_down <= 0; dn_cnt <= 0; up_cnt <= 0;
            rd <= 0; raw_x <= 0; raw_y <= 0; wcnt <= 0;
        end else case (st)
            ST_WAIT: if (pcnt >= POLL_CYC-1) begin pcnt <= 0; st <= ST_CHK; end else pcnt <= pcnt + 1;
            ST_CHK: if (irq_lo) begin
                    up_cnt <= 0;
                    if (dn_cnt != 4'd15) dn_cnt <= dn_cnt + 1;
                    if (dn_cnt >= DOWN_N-1) begin rd <= 0; wcnt <= 0; st <= ST_CSLO; end
                    else st <= ST_WAIT;
                end else begin
                    dn_cnt <= 0;
                    if (up_cnt >= UP_N-1) pen_down <= 0; else up_cnt <= up_cnt + 1;
                    st <= ST_WAIT;
                end
            ST_CSLO: begin t_cs <= 0; if (wcnt == CSW-1) begin wcnt <= 0; st <= ST_B0; end else wcnt <= wcnt + 1; end
            ST_B0:  begin spi_tx <= rd[0] ? 8'h90 : 8'hD0; spi_start <= 1; st <= ST_B0W; end
            ST_B0W: if (spi_done) st <= ST_B1;
            ST_B1:  begin spi_tx <= 8'h00; spi_start <= 1; st <= ST_B1W; end
            ST_B1W: if (spi_done) begin hi <= spi_rx; st <= ST_B2; end
            ST_B2:  begin spi_tx <= 8'h00; spi_start <= 1; st <= ST_B2W; end
            ST_B2W: if (spi_done) begin lo <= spi_rx; wcnt <= 0; st <= ST_CSHI; end
            ST_CSHI: begin t_cs <= 1; if (wcnt == CSW-1) begin wcnt <= 0; st <= ST_STORE; end else wcnt <= wcnt + 1; end
            ST_STORE: begin
                    case (rd) 2'd0: x1 <= val; 2'd1: y1 <= val; 2'd2: x2 <= val; default: y2 <= val; endcase
                    if (rd == 2'd3) st <= ST_EVAL; else begin rd <= rd + 1; st <= ST_CSLO; end
                end
            ST_EVAL: begin
                    if (dx <= TOL && dy <= TOL) begin
                        raw_x <= sx[12:1]; raw_y <= sy[12:1]; pt_valid <= 1; pen_down <= 1;
                    end
                    st <= ST_WAIT;
                end
            default: st <= ST_WAIT;
        endcase
    end
endmodule
