/*
    floating point multiply and add
    out_data [fp32] = (a[fp32] * b[fp32]) + c[fp32]
*/

module fp_fma 
#(
    parameter int LATENCY = 5
)(
    input  logic        clk, rst_n,
    input  logic        enable,
    input  logic        in_valid,
    input  logic [31:0] a, b, c,
    output logic        out_valid,
    output logic [31:0] out_data
);

    fp_fma_ip u_ip (
        .clk          (clk),
        .ena          ({3{enable}}),
        .fp32_mult_a  (a),
        .fp32_mult_b  (b),
        .fp32_adder_a (c),
        .fp32_result  (out_data)
    );

    // valid shift register
    logic [LATENCY-1:0] vsr, vsr_nxt;

    always_ff @(posedge clk) begin
        if (!rst_n)
            vsr <= '0;
        else
            vsr <= vsr_nxt;
    end

    always_comb begin
        vsr_nxt = vsr;
        if (enable)
            vsr_nxt = {vsr[LATENCY-2 : 0], in_valid};
    end

    assign out_valid = vsr[LATENCY-1];
endmodule
