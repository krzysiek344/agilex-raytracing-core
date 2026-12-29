module node_unit
    import rt_pkg::*;
#(
    parameter int ADDR_W = 11
)(
    input  logic clk,
    input  logic rst_n,

    // new ray in a slot
    input  logic      ray_wr_en,
    input  slot_t     ray_wr_slot,
    input  ray_prep_t ray_wr_data,

    // node to test
    input  slot_t       in_slot,
    input  logic [15:0] in_addr,
    input  logic        in_valid,

    // nearest hit so far, same cycle
    output slot_t      best_rd_slot,
    input  best_hit_t  best_rd,

    // scene_mem, data after RAM_LATENCY = 2
    output logic [ADDR_W-1:0] rd_addr,
    input  node_t             rd_data,

    output box_done_t done,
    output logic      done_valid,
    input  logic      done_ready,

    output logic      node_test         // 1 cycle per node test
);

localparam int SLOT_W = $bits(slot_t);

typedef struct packed {
    slot_t       slot;
    logic [15:0] addr;
} node_job_t;


//------------------------rays----------------------//

typedef struct packed {
    vec3_t      inv_dir;
    vec3_t      org_over_dir;
    logic [2:0] dir_neg;
    logic       any_hit;
} ray_box_t;

// build this memory from MLAB
(* ramstyle = "MLAB, no_rw_check" *)
ray_box_t ray_mem [TRAV_SLOTS];

always_ff @(posedge clk) begin
    if (ray_wr_en)
        ray_mem[ray_wr_slot] <= '{inv_dir:      ray_wr_data.inv_dir,
                                  org_over_dir: ray_wr_data.org_over_dir,
                                  dir_neg:      ray_wr_data.dir_neg,
                                  any_hit:      ray_wr_data.ray.any_hit};
end


//------------------------node queue----------------------//
// S1, S2: scene_mem read, the ray joins the node in S2   //

node_job_t node_job;
logic      node_job_valid;

logic      node_valid_s1, node_valid_s2;
slot_t     node_slot_s1,  node_slot_s2;
ray_box_t  ray_s2;
fp32_t     t_closest_s2,  t_closest_s2_nxt;

logic             box_valid;
child_hit_t [3:0] box_children;
slot_t            box_slot;
box_done_t        box_queue_in;

fifo_sync #(.WIDTH ($bits(node_job_t)), .DEPTH (TRAV_SLOTS)) u_node_queue (
    .clk,
    .rst_n,
    .in_data   ({in_slot, in_addr}),
    .in_valid  (in_valid),
    .in_ready  (),
    .out_data  (node_job),
    .out_valid (node_job_valid),
    .out_ready (1'b1)
);

assign rd_addr   = node_job.addr[ADDR_W-1:0];
assign node_test = node_job_valid;

always_ff @(posedge clk) begin
    if (!rst_n) begin
        node_valid_s1 <= 1'b0;
        node_valid_s2 <= 1'b0;
    end else begin
        node_valid_s1 <= node_job_valid;
        node_valid_s2 <= node_valid_s1;
    end
end

assign best_rd_slot = node_slot_s1;

always_ff @(posedge clk) begin
    node_slot_s1 <= node_job.slot;
    node_slot_s2 <= node_slot_s1;
    ray_s2       <= ray_mem[node_slot_s1];
    t_closest_s2 <= t_closest_s2_nxt;
end

always_comb begin
    t_closest_s2_nxt = ray_mem[node_slot_s1].any_hit ? ANY_HIT_T_MAX : FP_INF;
    if (best_rd.hit)
        t_closest_s2_nxt = best_rd.t;
end

box4_intersect #(.TAG_W (SLOT_W)) u_box4 (
    .clk,
    .rst_n,
    .in_valid     (node_valid_s2),
    .inv_dir      (ray_s2.inv_dir),
    .org_over_dir (ray_s2.org_over_dir),
    .dir_neg      (ray_s2.dir_neg),
    .t_closest    (t_closest_s2),
    .node         (rd_data),
    .in_tag       (node_slot_s2),
    .out_valid    (box_valid),
    .children     (box_children),
    .out_tag      (box_slot)
);

always_comb begin
    box_queue_in.slot  = box_slot;
    box_queue_in.count = '0;
    for (int c = 0; c < 4; c++) begin
        box_queue_in.count += 3'(box_children[c].hit);
        box_queue_in.children[c] = '{t_near: box_children[c].t_near[31:12],
                                     job:    '{leaf:      box_children[c].leaf,
                                               tri_count: box_children[c].tri_count,
                                               addr:      box_children[c].addr}};
    end
end

fifo_sync #(.WIDTH ($bits(box_done_t)), .DEPTH (TRAV_SLOTS)) u_box_queue (
    .clk,
    .rst_n,
    .in_data   (box_queue_in),
    .in_valid  (box_valid),
    .in_ready  (),
    .out_data  (done),
    .out_valid (done_valid),
    .out_ready (done_ready)
);

endmodule
