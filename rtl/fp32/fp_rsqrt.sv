/*
    floating point inverse square root
    out_data [fp32] = 1 / sqrt(a[fp32])
*/

module fp_rsqrt 
#(
    parameter int LATENCY = 11
)(
    input  logic        clk, rst_n,

    input  logic        in_valid,
    input  logic [31:0] a,
	 
    output logic        out_valid,
    output logic [31:0] out_data
);

    fp_rsqrt_ip u_ip (
        .clk    (clk),
        .areset (~rst_n),
        .a      (a),
        .q      (out_data)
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
			vsr_nxt = {vsr[LATENCY-2:0], in_valid};
    end

    assign out_valid = vsr[LATENCY-1];

endmodule
