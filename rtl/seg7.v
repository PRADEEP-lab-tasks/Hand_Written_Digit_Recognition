`timescale 1ns/1ps
// Basys 3 four-digit display (anodes and segments active low).
module seg7 (
    input  wire        clk,
    input  wire [15:0] value,
    input  wire [3:0]  en,
    input  wire        dash,
    output reg  [6:0]  seg,
    output reg  [3:0]  an
);
    reg [18:0] c = 0;
    always @(posedge clk) c <= c + 1;
    wire [1:0] d = c[18:17];
    wire [3:0] n = value[{d, 2'b00} +: 4];
    always @(posedge clk) begin
        an <= ~((4'b0001 << d) & en);
        if (dash) seg <= 7'b0111111;
        else case (n)
            4'h0: seg <= 7'b1000000; 4'h1: seg <= 7'b1111001; 4'h2: seg <= 7'b0100100; 4'h3: seg <= 7'b0110000;
            4'h4: seg <= 7'b0011001; 4'h5: seg <= 7'b0010010; 4'h6: seg <= 7'b0000010; 4'h7: seg <= 7'b1111000;
            4'h8: seg <= 7'b0000000; 4'h9: seg <= 7'b0010000; 4'hA: seg <= 7'b0001000; 4'hB: seg <= 7'b0000011;
            4'hC: seg <= 7'b1000110; 4'hD: seg <= 7'b0100001; 4'hE: seg <= 7'b0000110; default: seg <= 7'b0001110;
        endcase
    end
endmodule
