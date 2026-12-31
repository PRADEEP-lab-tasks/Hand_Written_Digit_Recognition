`timescale 1ns/1ps
// 784 -> H -> 10 integer MLP with ONE multiply-accumulate unit. About 784*H cycles (~1 ms for H=128).
// Bit-exact with python/hw_model.py : mlp_int().  H <= 128.
module mlp #(
    parameter integer H = 128, K1 = 11,
    parameter W1_FILE = "w1.mem", W2_FILE = "w2.mem", B1_FILE = "b1.mem", B2_FILE = "b2.mem"
) (
    input  wire        clk, rst, start,
    output wire [9:0]  img_addr,
    input  wire [7:0]  img_data,
    output reg         busy, done,
    output reg  [3:0]  digit,
    output reg  signed [31:0] best_logit
);
    reg signed [7:0]  w1_rom [0:784*H-1];
    reg signed [7:0]  w2_rom [0:10*H-1];
    reg signed [31:0] b1_rom [0:H-1];
    reg signed [31:0] b2_rom [0:9];
    reg        [7:0]  hid    [0:H-1];
    reg signed [31:0] logit_mem [0:9];          // testbench visibility

    initial begin
        $readmemh(W1_FILE, w1_rom);
        $readmemh(W2_FILE, w2_rom);
        $readmemh(B1_FILE, b1_rom);
        $readmemh(B2_FILE, b2_rom);
    end

    localparam [2:0] S_IDLE=0, S_RUN=1, S_DRAIN=2, S_FIN=3, S_STORE=4;
    reg [2:0]  st;
    reg        layer, drain;
    reg [6:0]  n_idx;
    reg [9:0]  i_idx;
    reg [16:0] w_addr;

    assign img_addr = i_idx;
    wire issue = (st == S_RUN);
    wire [9:0] last_i = layer ? (H - 1) : 10'd783;

    reg signed [7:0]  w1_q, w2_q;
    reg        [7:0]  hid_q;
    reg signed [31:0] b1_q, b2_q;
    always @(posedge clk) begin
        w1_q  <= w1_rom[w_addr];
        w2_q  <= w2_rom[w_addr[10:0]];
        hid_q <= hid[i_idx[6:0]];
        b1_q  <= b1_rom[n_idx];
        b2_q  <= b2_rom[n_idx[3:0]];
    end

    reg v1, f1, v2, f2;
    reg signed [16:0] prod;
    reg signed [31:0] acc, sum;
    wire signed [8:0] a_op = layer ? $signed({1'b0, hid_q}) : $signed({1'b0, img_data});
    wire signed [7:0] w_op = layer ? w2_q : w1_q;
    always @(posedge clk) begin
        v1 <= issue; f1 <= issue && (i_idx == 0);
        v2 <= v1;    f2 <= f1;
        prod <= a_op * w_op;
        if (v2) acc <= (f2 ? 32'sd0 : acc) + prod;
    end

    wire signed [31:0] rnd = sum + (32'sd1 <<< (K1 - 1));
    wire signed [31:0] shf = rnd >>> K1;
    wire [7:0] h_new = shf[31] ? 8'd0 : (|shf[30:8]) ? 8'd255 : shf[7:0];

    always @(posedge clk) begin
        done <= 0;
        if (rst) begin
            st <= S_IDLE; busy <= 0; digit <= 0; best_logit <= 0;
            layer <= 0; n_idx <= 0; i_idx <= 0; w_addr <= 0;
        end else case (st)
            S_IDLE: if (start) begin busy <= 1; layer <= 0; n_idx <= 0; i_idx <= 0; w_addr <= 0; st <= S_RUN; end
            S_RUN: begin
                w_addr <= w_addr + 1;
                if (i_idx == last_i) begin drain <= 0; st <= S_DRAIN; end else i_idx <= i_idx + 1;
            end
            S_DRAIN: begin drain <= 1; if (drain) st <= S_FIN; end
            S_FIN: begin sum <= acc + (layer ? b2_q : b1_q); st <= S_STORE; end
            S_STORE: begin
                i_idx <= 0; st <= S_RUN; n_idx <= n_idx + 1;
                if (!layer) begin
                    hid[n_idx] <= h_new;
                    if (n_idx == H - 1) begin layer <= 1; n_idx <= 0; w_addr <= 0; end
                end else begin
                    logit_mem[n_idx[3:0]] <= sum;
                    if (n_idx == 0 || sum > best_logit) begin best_logit <= sum; digit <= n_idx[3:0]; end
                    if (n_idx == 7'd9) begin done <= 1; busy <= 0; st <= S_IDLE; end
                end
            end
            default: st <= S_IDLE;
        endcase
    end
endmodule
