module leaf_unit
    import rt_pkg::*;
#(
    parameter int ADDR_W = 12
)(
    input  logic clk,
    input  logic rst_n,

    // new ray in a slot
    input  logic      ray_wr_en,
    input  slot_t     ray_wr_slot,
    input  ray_prep_t ray_wr_data,

    // leaf to test
    input  slot_t     in_slot,
    input  trav_job_t in_job,
    input  logic      in_valid,

    // scene_mem, data after RAM_LATENCY = 2
    output logic [ADDR_W-1:0] rd_addr,
    input  tri_t              rd_data,

    output leaf_done_t done,
    output logic       done_valid,
    input  logic       done_ready,

    output logic       tri_test         
);

typedef struct packed {
    slot_t     slot;
    trav_job_t job;
} leaf_job_t;

typedef struct packed {
    slot_t       slot;
    logic        any_hit;
    logic        first;        
    logic        last;
    logic [15:0] tri_id;
} tri_tag_t;


//------------------------rays----------------------//

typedef struct packed {
    vec3_t origin;
    vec3_t dir;
    logic  any_hit;
} ray_tri_t;

// build this memory from MLAB
(* ramstyle = "MLAB, no_rw_check" *)
ray_tri_t ray_mem [TRAV_SLOTS];

always_ff @(posedge clk) begin
    if (ray_wr_en)
        ray_mem[ray_wr_slot] <= '{origin:  ray_wr_data.ray.origin,
                                  dir:     ray_wr_data.ray.dir,
                                  any_hit: ray_wr_data.ray.any_hit};
end


//------------------------leaf queue----------------------//
// one triangle per cycle, the ray joins it in S2         //

leaf_job_t   leaf_job;
logic        leaf_job_valid;
logic [2:0]  tri_idx, tri_idx_nxt;         
logic        tri_last;
logic [15:0] tri_id;

logic     tri_valid_s1, tri_valid_s2;
tri_tag_t tri_tag_s1,   tri_tag_s1_nxt;
tri_tag_t tri_tag_s2,   tri_tag_s2_nxt;
ray_tri_t ray_s2;

logic     tri_valid, tri_hit;
fp32_t    tri_t_hit;
tri_tag_t tri_tag;

fifo_sync #(.WIDTH ($bits(leaf_job_t)), .DEPTH (TRAV_SLOTS)) u_leaf_queue (
    .clk,
    .rst_n,
    .in_data   ({in_slot, in_job}),
    .in_valid  (in_valid),
    .in_ready  (),
    .out_data  (leaf_job),
    .out_valid (leaf_job_valid),
    .out_ready (tri_last)
);

assign tri_id   = leaf_job.job.addr + 16'(tri_idx);
assign tri_last = (tri_idx + 1'b1 == leaf_job.job.tri_count);
assign rd_addr  = tri_id[ADDR_W-1:0];
assign tri_test = leaf_job_valid;

always_ff @(posedge clk) begin
    if (!rst_n) begin
        tri_idx      <= '0;
        tri_valid_s1 <= 1'b0;
        tri_valid_s2 <= 1'b0;
    end else begin
        tri_idx      <= tri_idx_nxt;
        tri_valid_s1 <= leaf_job_valid;
        tri_valid_s2 <= tri_valid_s1;
    end
end

always_ff @(posedge clk) begin
    tri_tag_s1 <= tri_tag_s1_nxt;
    tri_tag_s2 <= tri_tag_s2_nxt;
    ray_s2     <= ray_mem[tri_tag_s1.slot];
end

always_comb begin
    tri_idx_nxt = tri_idx;
    if (leaf_job_valid)
        tri_idx_nxt = tri_last ? '0 : tri_idx + 1'b1;

    tri_tag_s1_nxt = '{slot:    leaf_job.slot,
                       any_hit: 1'b0,           // known in S2
                       first:   (tri_idx == '0),
                       last:    tri_last,
                       tri_id:  tri_id};

    tri_tag_s2_nxt         = tri_tag_s1;
    tri_tag_s2_nxt.any_hit = ray_mem[tri_tag_s1.slot].any_hit;
end

tri_intersect #(.TAG_W ($bits(tri_tag_t))) u_tri (
    .clk,
    .rst_n,
    .in_valid  (tri_valid_s2),
    .origin    (ray_s2.origin),
    .dir       (ray_s2.dir),
    .tri_data  (rd_data),
    .in_tag    (tri_tag_s2),
    .out_valid (tri_valid),
    .hit       (tri_hit),
    .t         (tri_t_hit),
    .out_tag   (tri_tag)
);


//---------------nearest hit in the leaf---------------//
// triangles of one leaf come one after another         //

leaf_done_t leaf_acc, leaf_acc_nxt;
logic       leaf_acc_valid, leaf_acc_valid_nxt;     // leaf complete

always_ff @(posedge clk) begin
    if (!rst_n)
        leaf_acc_valid <= 1'b0;
    else
        leaf_acc_valid <= leaf_acc_valid_nxt;
end

always_ff @(posedge clk)
    leaf_acc <= leaf_acc_nxt;

always_comb begin
    leaf_acc_valid_nxt = tri_valid && tri_tag.last;
    leaf_acc_nxt       = leaf_acc;

    if (tri_valid) begin
        leaf_acc_nxt.slot    = tri_tag.slot;
        leaf_acc_nxt.any_hit = tri_tag.any_hit;
        if (tri_tag.first)
            leaf_acc_nxt.hit = 1'b0;

        // both t > 0, so the bits compare like unsigned integers
        if (tri_hit && (!leaf_acc_nxt.hit || (tri_t_hit < leaf_acc.t))) begin
            leaf_acc_nxt.hit    = 1'b1;
            leaf_acc_nxt.t      = tri_t_hit;
            leaf_acc_nxt.tri_id = tri_tag.tri_id;
        end
    end
end

fifo_sync #(.WIDTH ($bits(leaf_done_t)), .DEPTH (TRAV_SLOTS)) u_leaf_done_queue (
    .clk,
    .rst_n,
    .in_data   (leaf_acc),
    .in_valid  (leaf_acc_valid),
    .in_ready  (),
    .out_data  (done),
    .out_valid (done_valid),
    .out_ready (done_ready)
);

endmodule
