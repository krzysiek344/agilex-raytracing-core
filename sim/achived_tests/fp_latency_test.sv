/*
    fp latency test for Signal Tap
*/
module fp_latency_test (
    input logic clk, rst_n
);
    (* keep *) logic [5:0]  DEBUG_cnt;
    (* keep *) logic        DEBUG_sel;         
    (* keep *) logic        DEBUG_in_valid;
    (* keep *) logic        DEBUG_fma_v,  DEBUG_rcp_v,  DEBUG_rsqrt_v;
    (* keep *) logic [31:0] DEBUG_fma_q,  DEBUG_rcp_q,  DEBUG_rsqrt_q;

    logic [31:0] a, b, c, ra, sa;

    always_ff @(posedge clk) begin
        if (!rst_n) begin 
			  DEBUG_cnt <= '0; 
			  DEBUG_sel <= 1'b0; 
		  end else begin
            DEBUG_cnt <= DEBUG_cnt + 1'b1;
            if (DEBUG_cnt == '1) 
					DEBUG_sel <= ~DEBUG_sel;
        end
    end

    assign DEBUG_in_valid = (DEBUG_cnt == 0);

    //        sel=0                       sel=1
    // fma:   2*3 + 1 = 7 (40E00000)      fused test: 337FFFFF = 1 rounding, 0 = 2 roundings
    // rcp:   1/2   = 0.5 (3F000000)      1/0   = +inf (7F800000)
    // rsqrt: 1/√4  = 0.5 (3F000000)      1/√-1 = NaN  (7FC00000 or similar)
    assign a  = DEBUG_sel ? 32'h3F80_0001 : 32'h4000_0000;
    assign b  = DEBUG_sel ? 32'h3F7F_FFFF : 32'h4040_0000;
    assign c  = DEBUG_sel ? 32'hBF80_0000 : 32'h3F80_0000;
    assign ra = DEBUG_sel ? 32'h0000_0000 : 32'h4000_0000;
    assign sa = DEBUG_sel ? 32'hBF80_0000 : 32'h4080_0000;

    fp_fma   #(.LATENCY(5))  u_fma   (.clk, .rst_n, .enable(1'b1),  .in_valid(DEBUG_in_valid),
                                      .a, .b, .c, .out_valid(DEBUG_fma_v),   .out_data(DEBUG_fma_q));
    fp_rcp   #(.LATENCY(16)) u_rcp   (.clk, .rst_n, .in_valid(DEBUG_in_valid),
                                      .a(ra),     .out_valid(DEBUG_rcp_v),   .out_data(DEBUG_rcp_q));
    fp_rsqrt #(.LATENCY(11)) u_rsqrt (.clk, .rst_n, .in_valid(DEBUG_in_valid),
                                      .a(sa),     .out_valid(DEBUG_rsqrt_v), .out_data(DEBUG_rsqrt_q));
												  
endmodule