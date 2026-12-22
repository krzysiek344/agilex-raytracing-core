module ray_prep 
    import rt_pkg::*;
(
    input logic clk,
    input logic rst_n,

    input  ray_t in_ray,
    input  logic in_valid,
    output logic in_ready,

    output ray_prep_t out_ray,
    output logic      out_valid,
    input  logic      out_ready
);

localparam int FIFO_DEPTH = 32;

logic [5:0] credits, credits_nxt; // credits for fifo space

logic in_handshake;  // new ray enters pipeline
logic out_handshake; // the consumer takes a ray

assign in_ready      = (credits != '0);  
assign in_handshake  = (in_ready && in_valid);
assign out_handshake = (out_ready && out_valid);


//------------fifo credits---------------//
// takes new ray        -> credits ++
// pop ray to consumer  -> credits --

always_ff @(posedge clk) begin
    if (!rst_n)
        credits <= 6'd32;
    else 
        credits <= credits_nxt;
end

always_comb begin
    credits_nxt = credits;

    case({in_handshake, out_handshake})

        2'b10: credits_nxt = credits - 6'd1;
        2'b01: credits_nxt = credits + 6'd1;
        default: ;
    endcase
end


//--------------------------S1: -------------------------//
// check if any |dir| < dir epsilon (D_EPS) before 1/dir //
// if so, then |dir| = D_EPS                             //

logic valid_s1, valid_s1_nxt;
ray_t ray_s1, ray_s1_nxt;

always_ff @(posedge clk) begin
    if (!rst_n) 
        valid_s1 <= 1'b0;
    else
        valid_s1 <= valid_s1_nxt;
end

always_ff @(posedge clk)
    ray_s1 <= ray_s1_nxt;


always_comb begin
    valid_s1_nxt = in_handshake;
    ray_s1_nxt   = in_ray;

    for (int a = 0; a < 3; a++) begin

        if (in_ray.dir[a][30:0] < D_EPS[30:0])
            ray_s1_nxt.dir[a] = { in_ray.dir[a][31], D_EPS[30:0] };
    end
end


//---------------------inv_dir = 1/dir-------------------//

vec3_t inv_dir;
logic  rcp_valid [3];
ray_t  ray_rcp_dly [RCP_LATENCY];

always_ff @(posedge clk) begin
    ray_rcp_dly[0] <= ray_s1;

    for (int i = 1; i < RCP_LATENCY; i++) 
        ray_rcp_dly[i] <= ray_rcp_dly[i-1];
end

for (genvar a = 0; a < 3; a++) begin
    fp_rcp u_rcp (
        .clk       (clk),
        .rst_n     (rst_n),
        .in_valid  (valid_s1),
        .a         (ray_s1.dir[a]),
        .out_valid (rcp_valid[a]),
        .out_data  (inv_dir[a])
    );
end

//-------------------org_over_dir = -origin/dir-------------------//

vec3_t org_over_dir;
logic  fma_valid [3];
vec3_t inv_dir_fma_dly [FMA_LATENCY];
ray_t  ray_fma_dly     [FMA_LATENCY];


always_ff @(posedge clk) begin
    ray_fma_dly[0] <= ray_rcp_dly[RCP_LATENCY-1];
    inv_dir_fma_dly[0] <=  inv_dir;

    for (int i = 1; i < FMA_LATENCY; i++)  begin
        ray_fma_dly[i]     <= ray_fma_dly[i-1];
        inv_dir_fma_dly[i] <=  inv_dir_fma_dly[i-1];
    end
end

for (genvar a = 0; a < 3; a++) begin
    fp_fma u_fma (
        .clk       (clk),
        .rst_n     (rst_n),
        .enable    (1'b1),
        .in_valid  (rcp_valid[a]),
        .a         (inv_dir[a]),
        .b         (ray_rcp_dly[RCP_LATENCY-1].origin[a] ^ 32'h8000_0000), // -origin
        .c         (32'h8000_0000), // -0
        .out_valid (fma_valid[a]),
        .out_data  (org_over_dir[a])
    );
end


//------------------------output----------------------//

ray_prep_t fifo_in;

always_comb begin
    fifo_in.ray = ray_fma_dly[FMA_LATENCY-1];
    fifo_in.inv_dir = inv_dir_fma_dly [FMA_LATENCY-1];
    fifo_in.org_over_dir = org_over_dir;

    for (int a = 0; a < 3; a++)
        fifo_in.dir_neg[a] = ray_fma_dly[FMA_LATENCY-1].dir[a][31];
end

//--------------- output FIFO ---------------//
fifo_sync #(
    .WIDTH ($bits(ray_prep_t)),
    .DEPTH (FIFO_DEPTH)
) u_out_fifo (
    .clk       (clk),
    .rst_n     (rst_n),
    .in_data   (fifo_in),
    .in_valid  (fma_valid[AXIS_X]),
    .in_ready  (),                  // never full, guaranteed by credits
    .out_data  (out_ray),
    .out_valid (out_valid),
    .out_ready (out_ready)
);


endmodule