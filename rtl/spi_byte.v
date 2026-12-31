`timescale 1ns/1ps
// SPI mode 0, MSB first, one byte per start pulse. SCK = clk/(2*DIV). CS is the caller's job.
module spi_byte #(parameter integer DIV = 4) (
    input  wire       clk, rst, start,
    input  wire [7:0] tx,
    output reg  [7:0] rx,
    output reg        busy, done, sck,
    output wire       mosi,
    input  wire       miso
);
    reg [7:0]  sh;
    reg [3:0]  bitn;
    reg [15:0] cnt;
    assign mosi = sh[7];
    always @(posedge clk) begin
        done <= 1'b0;
        if (rst) begin
            busy <= 0; sck <= 0; cnt <= 0; bitn <= 0; sh <= 0; rx <= 0;
        end else if (!busy) begin
            sck <= 0;
            if (start) begin sh <= tx; busy <= 1; cnt <= 0; bitn <= 0; end
        end else if (cnt == DIV - 1) begin
            cnt <= 0;
            if (!sck) begin sck <= 1; rx <= {rx[6:0], miso}; end
            else begin
                sck <= 0; sh <= {sh[6:0], 1'b0}; bitn <= bitn + 1'b1;
                if (bitn == 4'd7) begin busy <= 0; done <= 1; end
            end
        end else cnt <= cnt + 1'b1;
    end
endmodule
