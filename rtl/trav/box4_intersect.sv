/*
    ray - 4 boxes intersection (slab test), one BVH4 node

*/

module box4_intersect
    import rt_pkg::*;
#(
    parameter int TAG_W = 16 // ray identifier width
)(
    input  logic clk,
    input  logic rst_n,

    input  logic             in_valid,
    input  vec3_t            inv_dir,
    input  vec3_t            org_over_dir,
    input  logic [2:0]       dir_neg,
    input  fp32_t            t_closest,     // nearest triangle hit so far, +inf if none
    input  node_t            node,
    input  logic [TAG_W-1:0] in_tag,

    output logic             out_valid,
    output child_hit_t [3:0] children,      // fields valid only when hit = 1
    output logic [TAG_W-1:0] out_tag
);

typedef logic [3:0][2:0][7:0] planes_t;     // [child][axis]


//--------------------------S1: -------------------------//
// A = inv_dir * 2^e, only the exponent changes, no DSP  //
// dir < 0 -> the ray enters through the hi plane        //

logic    valid_s1, valid_s1_nxt;
vec3_t   scale_s1, scale_s1_nxt;    // A
planes_t q_near_s1, q_near_s1_nxt;
planes_t q_far_s1, q_far_s1_nxt;
vec3_t   p_s1, p_s1_nxt;
vec3_t   inv_dir_s1, inv_dir_s1_nxt;
vec3_t   org_over_dir_s1, org_over_dir_s1_nxt;

always_ff @(posedge clk) begin
    if (!rst_n)
        valid_s1 <= 1'b0;
    else
        valid_s1 <= valid_s1_nxt;
end

always_ff @(posedge clk) begin
    scale_s1        <= scale_s1_nxt;
    q_near_s1       <= q_near_s1_nxt;
    q_far_s1        <= q_far_s1_nxt;
    p_s1            <= p_s1_nxt;
    inv_dir_s1      <= inv_dir_s1_nxt;
    org_over_dir_s1 <= org_over_dir_s1_nxt;
end

always_comb begin
    valid_s1_nxt        = in_valid;
    p_s1_nxt            = node.p;
    inv_dir_s1_nxt      = inv_dir;
    org_over_dir_s1_nxt = org_over_dir;

    for (int a = 0; a < 3; a++) begin
        // no overflow check: |inv_dir| <= 2^40 (D_EPS) and e >= -100 (E_MIN in pack.py)
        scale_s1_nxt[a]        = inv_dir[a];
        scale_s1_nxt[a][30:23] = inv_dir[a][30:23] + node.e[a];

        for (int c = 0; c < 4; c++) begin
            q_near_s1_nxt[c][a] = node.q[c][a][ dir_neg[a]];
            q_far_s1_nxt[c][a]  = node.q[c][a][!dir_neg[a]];
        end
    end
end


//--------------B = p * inv_dir + org_over_dir--------------//
// t of the node corner p, shared by the 4 children         //

vec3_t   t_corner;                  // B
logic    corner_valid [3];
vec3_t   scale_dly  [FMA_LATENCY];
planes_t q_near_dly [FMA_LATENCY];
planes_t q_far_dly  [FMA_LATENCY];

always_ff @(posedge clk) begin
    scale_dly[0]  <= scale_s1;
    q_near_dly[0] <= q_near_s1;
    q_far_dly[0]  <= q_far_s1;

    for (int i = 1; i < FMA_LATENCY; i++) begin
        scale_dly[i]  <= scale_dly[i-1];
        q_near_dly[i] <= q_near_dly[i-1];
        q_far_dly[i]  <= q_far_dly[i-1];
    end
end

for (genvar a = 0; a < 3; a++) begin
    fp_fma u_fma_corner (
        .clk       (clk),
        .rst_n     (rst_n),
        .enable    (1'b1),
        .in_valid  (valid_s1),
        .a         (p_s1[a]),
        .b         (inv_dir_s1[a]),
        .c         (org_over_dir_s1[a]),
        .out_valid (corner_valid[a]),
        .out_data  (t_corner[a])
    );
end


//-------------------t = q * A + B, 24 planes-------------------//

vec3_t t_near [4];
vec3_t t_far  [4];
logic  planes_valid [4][3];

for (genvar c = 0; c < 4; c++) begin
    for (genvar a = 0; a < 3; a++) begin
        fp_fma u_fma_near (
            .clk       (clk),
            .rst_n     (rst_n),
            .enable    (1'b1),
            .in_valid  (corner_valid[a]),
            .a         (uint_to_fp32(16'(q_near_dly[FMA_LATENCY-1][c][a]))),
            .b         (scale_dly[FMA_LATENCY-1][a]),
            .c         (t_corner[a]),
            .out_valid (planes_valid[c][a]),
            .out_data  (t_near[c][a])
        );

        fp_fma u_fma_far (
            .clk       (clk),
            .rst_n     (rst_n),
            .enable    (1'b1),
            .in_valid  (corner_valid[a]),
            .a         (uint_to_fp32(16'(q_far_dly[FMA_LATENCY-1][c][a]))),
            .b         (scale_dly[FMA_LATENCY-1][a]),
            .c         (t_corner[a]),
            .out_valid (),
            .out_data  (t_far[c][a])
        );
    end
end


//---------t_closest, child addresses and tag wait for the FP path---------//

localparam int T_WAIT    = 1 + 2*FMA_LATENCY;   // S1 + FP path
localparam int META_WAIT = T_WAIT + 2;          // + S2, S3
localparam int TAG_WAIT  = META_WAIT + 3;       // + S4, S5, S6

fp32_t             t_closest_dly [T_WAIT];
child_meta_t [3:0] meta_dly      [META_WAIT];
logic [15:0]       node_base_dly [META_WAIT];
logic [15:0]       tri_base_dly  [META_WAIT];
logic [TAG_W-1:0]  tag_dly       [TAG_WAIT];

always_ff @(posedge clk) begin
    t_closest_dly[0] <= t_closest;
    meta_dly[0]      <= node.meta;
    node_base_dly[0] <= node.node_base;
    tri_base_dly[0]  <= node.tri_base;
    tag_dly[0]       <= in_tag;

    for (int i = 1; i < T_WAIT; i++)
        t_closest_dly[i] <= t_closest_dly[i-1];

    for (int i = 1; i < META_WAIT; i++) begin
        meta_dly[i]      <= meta_dly[i-1];
        node_base_dly[i] <= node_base_dly[i-1];
        tri_base_dly[i]  <= tri_base_dly[i-1];
    end

    for (int i = 1; i < TAG_WAIT; i++)
        tag_dly[i] <= tag_dly[i-1];
end


//-----------------------S2, S3: ------------------------//
// t_min = max(t_near, 0),  t_max = min(t_far, t_closest) //
// t can be negative (box behind the ray) -> fp_min/max   //

logic  valid_s2, valid_s2_nxt;
logic  valid_s3, valid_s3_nxt;
fp32_t near_xy_s2 [4], near_xy_s2_nxt [4];
fp32_t near_z0_s2 [4], near_z0_s2_nxt [4];
fp32_t far_xy_s2  [4], far_xy_s2_nxt  [4];
fp32_t far_zc_s2  [4], far_zc_s2_nxt  [4];
fp32_t t_min_s3   [4], t_min_s3_nxt   [4];
fp32_t t_max_s3   [4], t_max_s3_nxt   [4];

always_ff @(posedge clk) begin
    if (!rst_n) begin
        valid_s2 <= 1'b0;
        valid_s3 <= 1'b0;
    end else begin
        valid_s2 <= valid_s2_nxt;
        valid_s3 <= valid_s3_nxt;
    end
end

always_ff @(posedge clk) begin
    near_xy_s2 <= near_xy_s2_nxt;
    near_z0_s2 <= near_z0_s2_nxt;
    far_xy_s2  <= far_xy_s2_nxt;
    far_zc_s2  <= far_zc_s2_nxt;
    t_min_s3   <= t_min_s3_nxt;
    t_max_s3   <= t_max_s3_nxt;
end

always_comb begin
    valid_s2_nxt = planes_valid[0][AXIS_X];
    valid_s3_nxt = valid_s2;

    for (int c = 0; c < 4; c++) begin
        near_xy_s2_nxt[c] = fp_max(t_near[c][AXIS_X], t_near[c][AXIS_Y]);
        near_z0_s2_nxt[c] = fp_max(t_near[c][AXIS_Z], 32'h0000_0000);
        far_xy_s2_nxt[c]  = fp_min(t_far[c][AXIS_X], t_far[c][AXIS_Y]);
        far_zc_s2_nxt[c]  = fp_min(t_far[c][AXIS_Z], t_closest_dly[T_WAIT-1]);

        t_min_s3_nxt[c] = fp_max(near_xy_s2[c], near_z0_s2[c]);
        t_max_s3_nxt[c] = fp_min(far_xy_s2[c], far_zc_s2[c]);
    end
end


//--------------------------S4: -------------------------//
// hit and address of every child                        //
// node: node_base + number of nodes before it           //
// leaf: tri_base  + number of triangles before it       //

typedef struct packed {
    logic [1:0] index;      // position in the node, 0..3
    child_hit_t child;
} sort_item_t;

logic             valid_s4, valid_s4_nxt;
sort_item_t [3:0] item_s4, item_s4_nxt;

child_meta_t [3:0] meta;
logic [15:0]       node_addr, tri_addr;
logic              child_hit;

always_ff @(posedge clk) begin
    if (!rst_n)
        valid_s4 <= 1'b0;
    else
        valid_s4 <= valid_s4_nxt;
end

always_ff @(posedge clk)
    item_s4 <= item_s4_nxt;

always_comb begin
    valid_s4_nxt = valid_s3;

    meta      = meta_dly[META_WAIT-1];
    node_addr = node_base_dly[META_WAIT-1];
    tri_addr  = tri_base_dly[META_WAIT-1];

    for (int c = 0; c < 4; c++) begin
        child_hit = (meta[c].kind != CHILD_EMPTY) && !fp_lt(t_max_s3[c], t_min_s3[c]);

        item_s4_nxt[c].child.hit       = child_hit;
        item_s4_nxt[c].child.leaf      = (meta[c].kind == CHILD_LEAF);
        item_s4_nxt[c].child.tri_count = meta[c].tri_count;
        item_s4_nxt[c].child.addr      = (meta[c].kind == CHILD_LEAF) ? tri_addr : node_addr;
        item_s4_nxt[c].child.t_near    = t_min_s3[c];
        item_s4_nxt[c].index           = 2'(c);

        if (meta[c].kind == CHILD_NODE)
            node_addr = node_addr + 16'd1;
        if (meta[c].kind == CHILD_LEAF)
            tri_addr = tri_addr + 16'(meta[c].tri_count);
    end
end


//----------------------S5, S6, output: ----------------------//
// sorting network, 5 comparators:                            //
// S5: (0,1) (2,3)    S6: (0,2) (1,3)    output: (1,2)        //

logic             valid_s5, valid_s5_nxt;
logic             valid_s6, valid_s6_nxt;
logic             out_valid_nxt;
sort_item_t [3:0] item_s5, item_s5_nxt;
sort_item_t [3:0] item_s6, item_s6_nxt;
sort_item_t [1:0] middle;
child_hit_t [3:0] children_nxt;
logic [TAG_W-1:0] out_tag_nxt;

// 1 when b goes before a: hits first, then smaller t_near, equal t_near by index
// t_near >= 0, so its bits compare like an unsigned integer
function automatic logic is_before(input sort_item_t b, a);
    return {!b.child.hit, b.child.t_near, b.index} < {!a.child.hit, a.child.t_near, a.index};
endfunction

// returns {second, first}
function automatic sort_item_t [1:0] sort2(input sort_item_t a, b);
    return is_before(b, a) ? {a, b} : {b, a};
endfunction

always_ff @(posedge clk) begin
    if (!rst_n) begin
        valid_s5  <= 1'b0;
        valid_s6  <= 1'b0;
        out_valid <= 1'b0;
    end else begin
        valid_s5  <= valid_s5_nxt;
        valid_s6  <= valid_s6_nxt;
        out_valid <= out_valid_nxt;
    end
end

always_ff @(posedge clk) begin
    item_s5  <= item_s5_nxt;
    item_s6  <= item_s6_nxt;
    children <= children_nxt;
    out_tag  <= out_tag_nxt;
end

always_comb begin
    valid_s5_nxt  = valid_s4;
    valid_s6_nxt  = valid_s5;
    out_valid_nxt = valid_s6;
    out_tag_nxt   = tag_dly[TAG_WAIT-1];

    {item_s5_nxt[1], item_s5_nxt[0]} = sort2(item_s4[0], item_s4[1]);
    {item_s5_nxt[3], item_s5_nxt[2]} = sort2(item_s4[2], item_s4[3]);

    {item_s6_nxt[2], item_s6_nxt[0]} = sort2(item_s5[0], item_s5[2]);
    {item_s6_nxt[3], item_s6_nxt[1]} = sort2(item_s5[1], item_s5[3]);

    {middle[1], middle[0]} = sort2(item_s6[1], item_s6[2]);

    children_nxt[0] = item_s6[0].child;
    children_nxt[1] = middle[0].child;
    children_nxt[2] = middle[1].child;
    children_nxt[3] = item_s6[3].child;
end


endmodule
