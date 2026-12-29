/*
    ray - triangle intersection (Baldwin-Weber methode)
    descr: TODO
*/

module tri_intersect
    import rt_pkg::*;
#(
    parameter int TAG_W = 16 // ray indentifier width
)(
    input  logic clk,
    input  logic rst_n,

    input  logic             in_valid,
    input  vec3_t            origin,
    input  vec3_t            dir,
    input  tri_t             tri_data,
    input  logic [TAG_W-1:0] in_tag,

    output logic             out_valid,
    output logic             hit,
    output fp32_t            t,         // valid only when hit = 1  
    output logic [TAG_W-1:0] out_tag
);

localparam fp32_t FP_ONE       = 32'h3F80_0000;
localparam fp32_t FP_NEG_ZERO  = 32'h8000_0000;  // x + (-0) = x, also for x = -0
localparam fp32_t NEG_EDGE_EPS = EDGE_EPS ^ 32'h8000_0000;

localparam int K = 0;
localparam int A = 1;
localparam int B = 2;

localparam int U = 0;
localparam int V = 1;
localparam int Z = 2;


//--------------------------S1: -------------------------//
// k = x ->   a = y, b = z                               //
// k = y ->   a = x, b = z                               //
// k = z ->   a = y, b = x                               //

logic  valid_s1, valid_s1_nxt;
vec3_t org_s1, org_s1_nxt;
vec3_t dir_s1, dir_s1_nxt;
tri_t  tri_s1, tri_s1_nxt;

always_ff @(posedge clk) begin
    if (!rst_n)
        valid_s1 <= 1'b0;
    else
        valid_s1 <= valid_s1_nxt;
end

always_ff @(posedge clk) begin
    org_s1 <= org_s1_nxt;
    dir_s1 <= dir_s1_nxt;
    tri_s1 <= tri_s1_nxt;
end

always_comb begin
    valid_s1_nxt = in_valid;
    tri_s1_nxt   = tri_data;

    case (tri_data.k)
        2'd0: begin     // k = x
            org_s1_nxt = {origin[AXIS_Z], origin[AXIS_Y], origin[AXIS_X]};  // {b, a, k}
            dir_s1_nxt = {dir[AXIS_Z],    dir[AXIS_Y],    dir[AXIS_X]};
        end
        2'd1: begin     // k = y
            org_s1_nxt = {origin[AXIS_X], origin[AXIS_Z], origin[AXIS_Y]};
            dir_s1_nxt = {dir[AXIS_X],    dir[AXIS_Z],    dir[AXIS_Y]};
        end
        default: begin  // k = z
            org_s1_nxt = {origin[AXIS_Y], origin[AXIS_X], origin[AXIS_Z]};
            dir_s1_nxt = {dir[AXIS_Y],    dir[AXIS_X],    dir[AXIS_Z]};
        end
    endcase
end


//---------------ray in triangle space, axis b---------------//
// org_b = m1 * org.b + m2                                   //
// dir_b = m1 * dir.b          (row z: + dir.k)              //

vec3_t org_b, dir_b;
logic  b_valid [3];

for (genvar r = 0; r < 3; r++) begin
    fp_fma u_fma_org_b (
        .clk       (clk),
        .rst_n     (rst_n),
        .enable    (1'b1),
        .in_valid  (valid_s1),
        .a         (tri_s1.m[3*r + 1]),
        .b         (org_s1[B]),
        .c         (tri_s1.m[3*r + 2]),
        .out_valid (),
        .out_data  (org_b[r])
    );

    fp_fma u_fma_dir_b (
        .clk       (clk),
        .rst_n     (rst_n),
        .enable    (1'b1),
        .in_valid  (valid_s1),
        .a         (tri_s1.m[3*r + 1]),
        .b         (dir_s1[B]),
        .c         ((r == Z) ? dir_s1[K] : FP_NEG_ZERO),
        .out_valid (b_valid[r]),
        .out_data  (dir_b[r])
    );
end


//---------------ray in triangle space, axis a---------------//
// org_ab  = m0 * org.a + org_b                              //
// dir_uvz = m0 * dir.a + dir_b                              //

vec3_t org_ab, dir_uvz;
logic  dir_valid [3];
vec3_t org_dly [FMA_LATENCY];
vec3_t dir_dly [FMA_LATENCY];
tri_t  tri_dly [FMA_LATENCY];

always_ff @(posedge clk) begin
    org_dly[0] <= org_s1;
    dir_dly[0] <= dir_s1;
    tri_dly[0] <= tri_s1;

    for (int i = 1; i < FMA_LATENCY; i++) begin
        org_dly[i] <= org_dly[i-1];
        dir_dly[i] <= dir_dly[i-1];
        tri_dly[i] <= tri_dly[i-1];
    end
end

for (genvar r = 0; r < 3; r++) begin
    fp_fma u_fma_org_a (
        .clk       (clk),
        .rst_n     (rst_n),
        .enable    (1'b1),
        .in_valid  (b_valid[r]),
        .a         (tri_dly[FMA_LATENCY-1].m[3*r]),
        .b         (org_dly[FMA_LATENCY-1][A]),
        .c         (org_b[r]),
        .out_valid (),
        .out_data  (org_ab[r])
    );

    fp_fma u_fma_dir_a (
        .clk       (clk),
        .rst_n     (rst_n),
        .enable    (1'b1),
        .in_valid  (b_valid[r]),
        .a         (tri_dly[FMA_LATENCY-1].m[3*r]),
        .b         (dir_dly[FMA_LATENCY-1][A]),
        .c         (dir_b[r]),
        .out_valid (dir_valid[r]),
        .out_data  (dir_uvz[r])
    );
end


//-------------------org_z = org.k + org_ab.z-------------------//
// runs in parallel with 1/dir_z, then waits for it             //

localparam int ORG_Z_WAIT = RCP_LATENCY - FMA_LATENCY;

fp32_t org_z;
fp32_t org_k_dly [FMA_LATENCY];
fp32_t org_z_dly [ORG_Z_WAIT];

always_ff @(posedge clk) begin
    org_k_dly[0] <= org_dly[FMA_LATENCY-1][K];
    org_z_dly[0] <= org_z;

    for (int i = 1; i < FMA_LATENCY; i++)
        org_k_dly[i] <= org_k_dly[i-1];

    for (int i = 1; i < ORG_Z_WAIT; i++)
        org_z_dly[i] <= org_z_dly[i-1];
end

fp_fma u_fma_org_z (
    .clk       (clk),
    .rst_n     (rst_n),
    .enable    (1'b1),
    .in_valid  (dir_valid[Z]),
    .a         (org_k_dly[FMA_LATENCY-1]),
    .b         (FP_ONE),
    .c         (org_ab[Z]),
    .out_valid (),
    .out_data  (org_z)
);


//---------------------inv_dir_z = 1/dir_z-------------------//

fp32_t inv_dir_z;
logic  rcp_valid;

fp_rcp u_rcp (
    .clk       (clk),
    .rst_n     (rst_n),
    .in_valid  (dir_valid[Z]),
    .a         (dir_uvz[Z]),
    .out_valid (rcp_valid),
    .out_data  (inv_dir_z)
);


//-------------------t_hit = -org_z/dir_z-------------------//

fp32_t t_hit;
logic  t_valid;

fp_fma u_fma_t (
    .clk       (clk),
    .rst_n     (rst_n),
    .enable    (1'b1),
    .in_valid  (rcp_valid),
    .a         (org_z_dly[ORG_Z_WAIT-1] ^ 32'h8000_0000), // -org_z
    .b         (inv_dir_z),
    .c         (FP_NEG_ZERO),
    .out_valid (t_valid),
    .out_data  (t_hit)
);


//----------------hit point: uv = t_hit * dir + org----------------//

localparam int UV_WAIT = RCP_LATENCY + FMA_LATENCY;  // u, v rows wait for t_hit

logic [1:0][31:0] uv;
logic             uv_valid [2];
vec3_t            org_ab_dly  [UV_WAIT];
vec3_t            dir_uvz_dly [UV_WAIT];

always_ff @(posedge clk) begin
    org_ab_dly[0]  <= org_ab;
    dir_uvz_dly[0] <= dir_uvz;

    for (int i = 1; i < UV_WAIT; i++) begin
        org_ab_dly[i]  <= org_ab_dly[i-1];
        dir_uvz_dly[i] <= dir_uvz_dly[i-1];
    end
end

for (genvar r = 0; r < 2; r++) begin
    fp_fma u_fma_uv (
        .clk       (clk),
        .rst_n     (rst_n),
        .enable    (1'b1),
        .in_valid  (t_valid),
        .a         (t_hit),
        .b         (dir_uvz_dly[UV_WAIT-1][r]),
        .c         (org_ab_dly[UV_WAIT-1][r]),
        .out_valid (uv_valid[r]),
        .out_data  (uv[r])
    );
end


//---------------------uv_sum = u + v---------------------//

fp32_t            uv_sum;
logic             sum_valid;
logic [1:0][31:0] uv_dly [FMA_LATENCY];

always_ff @(posedge clk) begin
    uv_dly[0] <= uv;

    for (int i = 1; i < FMA_LATENCY; i++)
        uv_dly[i] <= uv_dly[i-1];
end

fp_fma u_fma_sum (
    .clk       (clk),
    .rst_n     (rst_n),
    .enable    (1'b1),
    .in_valid  (uv_valid[U]),
    .a         (uv[U]),
    .b         (FP_ONE),
    .c         (uv[V]),
    .out_valid (sum_valid),
    .out_data  (uv_sum)
);


//---------------t_hit and tag wait for uv_sum---------------//

localparam int T_WAIT   = 2*FMA_LATENCY;
localparam int TAG_WAIT = 1 + 5*FMA_LATENCY + RCP_LATENCY;  // S1 + FP path

fp32_t            t_dly   [T_WAIT];
logic [TAG_W-1:0] tag_dly [TAG_WAIT];

always_ff @(posedge clk) begin
    t_dly[0]   <= t_hit;
    tag_dly[0] <= in_tag;

    for (int i = 1; i < T_WAIT; i++)
        t_dly[i] <= t_dly[i-1];

    for (int i = 1; i < TAG_WAIT; i++)
        tag_dly[i] <= tag_dly[i-1];
end


//------------------------output----------------------//

logic             out_valid_nxt;
logic             hit_nxt;
fp32_t            t_nxt;
logic [TAG_W-1:0] out_tag_nxt;

logic t_ok;         // 0 < t < inf, false also for dir_z = 0 (t = inf or NaN)
logic inside_tri;

always_ff @(posedge clk) begin
    if (!rst_n)
        out_valid <= 1'b0;
    else
        out_valid <= out_valid_nxt;
end

always_ff @(posedge clk) begin
    hit     <= hit_nxt;
    t       <= t_nxt;
    out_tag <= out_tag_nxt;
end

always_comb begin
    out_valid_nxt = sum_valid;
    t_nxt         = t_dly[T_WAIT-1];
    out_tag_nxt   = tag_dly[TAG_WAIT-1];

    t_ok = !t_nxt[31] && (t_nxt[30:0] != '0) && (t_nxt[30:23] != 8'hFF);

    // u, v can be negative
    inside_tri = !fp_lt(uv_dly[FMA_LATENCY-1][U], NEG_EDGE_EPS) &&
                 !fp_lt(uv_dly[FMA_LATENCY-1][V], NEG_EDGE_EPS) &&
                 !fp_lt(ONE_PLUS_EPS, uv_sum);

    hit_nxt = t_ok && inside_tri;
end


endmodule
