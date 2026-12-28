/*
    BVH4 traversal, closest hit, one ray at a time
*/

module trav_fsm
    import rt_pkg::*;
#(
    parameter int NODE_ADDR_W = 11,
    parameter int TRI_ADDR_W  = 12
)(
    input  logic clk,
    input  logic rst_n,

    input  ray_prep_t in_ray,
    input  logic      in_valid,
    output logic      in_ready,

    output hit_t out_hit,
    output logic out_valid,
    input  logic out_ready,

    // scene_mem read ports, data after RAM_LATENCY
    output logic [NODE_ADDR_W-1:0] node_rd_addr,
    input  node_t                  node_rd_data,
    output logic [TRI_ADDR_W-1:0]  tri_rd_addr,
    input  tri_t                   tri_rd_data,

    // status
    output logic node_test,         // 1 cycle per node test
    output logic tri_test,          // 1 cycle per triangle test
    output logic stack_overflow     // stays 1 until reset, the image may have wrong pixels
);

typedef enum logic [2:0] {
    ST_IDLE,
    ST_NODE,            // node address to scene_mem
    ST_NODE_WAIT,       // wait for box4_intersect
    ST_PUSH,            // farther children to the stack, one per cycle
    ST_LEAF,            // triangle addresses to scene_mem, one per cycle
    ST_LEAF_WAIT,       // wait for the last triangle of the leaf
    ST_POP,
    ST_DONE
} state_t;

typedef struct packed {
    logic        leaf;          // 0: addr = node, 1: addr = first triangle
    logic [2:0]  tri_count;     // 1..4 for a leaf
    logic [15:0] addr;
} job_t;

typedef struct packed {
    logic [19:0] t_near;        // upper bits of FP32, never larger than the full value
    job_t        job;
} stack_entry_t;

typedef struct packed {
    logic        last;          // last triangle of the leaf
    logic [15:0] tri_id;
} tri_tag_t;

localparam int SP_W = $clog2(TRAV_STACK_DEPTH);


function automatic job_t child_job(input child_hit_t child);
    return '{leaf: child.leaf, tri_count: child.tri_count, addr: child.addr};
endfunction

function automatic state_t job_state(input job_t job);
    return job.leaf ? ST_LEAF : ST_NODE;
endfunction


state_t           state,     state_nxt;
ray_prep_t        ray,       ray_nxt;
job_t             job,       job_nxt;
logic             best_hit,  best_hit_nxt;      // nearest hit so far
fp32_t            best_t,    best_t_nxt;        // +inf if none
logic [15:0]      best_tri,  best_tri_nxt;
child_hit_t [3:0] children,  children_nxt;      // waiting for push
logic [1:0]       push_idx,  push_idx_nxt;
logic [SP_W:0]    sp,        sp_nxt;            // number of entries on the stack
logic             stack_overflow_nxt;

logic             box_valid;
child_hit_t [3:0] box_children;                 // sorted, nearest first

logic             tri_valid;
logic             tri_hit;
fp32_t            tri_t_hit;
tri_tag_t         tri_tag;


//------------------------stack----------------------//

stack_entry_t push_entry, top_entry;
logic         push_en;

// build this memory from MLAB
(* ramstyle = "MLAB, no_rw_check" *)
stack_entry_t stack [TRAV_STACK_DEPTH];

always_ff @(posedge clk) begin
    if (push_en)
        stack[sp[SP_W-1:0]] <= push_entry;
end

assign top_entry  = stack[SP_W'(sp - 1'b1)];
assign push_entry = '{t_near: children[push_idx].t_near[31:12],
                      job:    child_job(children[push_idx])};


//------------------------control----------------------//

assign in_ready  = (state == ST_IDLE);
assign out_valid = (state == ST_DONE);
assign node_test = (state == ST_NODE);
assign tri_test  = (state == ST_LEAF);

always_ff @(posedge clk) begin
    if (!rst_n) begin
        state          <= ST_IDLE;
        stack_overflow <= 1'b0;
    end else begin
        state          <= state_nxt;
        stack_overflow <= stack_overflow_nxt;
    end
end

always_ff @(posedge clk) begin
    ray      <= ray_nxt;
    job      <= job_nxt;
    best_hit <= best_hit_nxt;
    best_t   <= best_t_nxt;
    best_tri <= best_tri_nxt;
    children <= children_nxt;
    push_idx <= push_idx_nxt;
    sp       <= sp_nxt;
end

always_comb begin
    state_nxt          = state;
    ray_nxt            = ray;
    job_nxt            = job;
    best_hit_nxt       = best_hit;
    best_t_nxt         = best_t;
    best_tri_nxt       = best_tri;
    children_nxt       = children;
    push_idx_nxt       = push_idx;
    sp_nxt             = sp;
    stack_overflow_nxt = stack_overflow;
    push_en            = 1'b0;

    case (state)
        ST_IDLE: begin
            if (in_valid) begin
                state_nxt    = ST_NODE;
                ray_nxt      = in_ray;
                job_nxt      = '0;                  // root node
                best_hit_nxt = 1'b0;
                best_t_nxt   = FP_INF;
                sp_nxt       = '0;
            end
        end

        ST_NODE: state_nxt = ST_NODE_WAIT;

        ST_NODE_WAIT: begin
            if (box_valid) begin
                children_nxt = box_children;
                push_idx_nxt = 2'd3;                // farthest first, so the nearest is on top
                job_nxt      = child_job(box_children[0]);

                if (!box_children[0].hit)
                    state_nxt = ST_POP;
                else if (box_children[1].hit)
                    state_nxt = ST_PUSH;
                else
                    state_nxt = job_state(job_nxt);
            end
        end

        ST_PUSH: begin
            if (children[push_idx].hit) begin
                if (sp[SP_W]) begin
                    stack_overflow_nxt = 1'b1;      // full, this child is lost
                end else begin
                    push_en = 1'b1;
                    sp_nxt  = sp + 1'b1;
                end
            end

            push_idx_nxt = push_idx - 1'b1;
            if (push_idx == 2'd1)
                state_nxt = job_state(job);
        end

        ST_LEAF: begin
            job_nxt.addr      = job.addr + 1'b1;
            job_nxt.tri_count = job.tri_count - 1'b1;
            if (job.tri_count == 3'd1)
                state_nxt = ST_LEAF_WAIT;
        end

        ST_LEAF_WAIT: begin
            if (tri_valid && tri_tag.last)
                state_nxt = ST_POP;
        end

        ST_POP: begin
            if (sp == '0) begin
                state_nxt = ST_DONE;
            end else begin
                sp_nxt  = sp - 1'b1;
                job_nxt = top_entry.job;
                // both >= 0, so the bits compare like unsigned integers
                if ({top_entry.t_near, 12'd0} <= best_t)
                    state_nxt = job_state(job_nxt);
            end
        end

        ST_DONE: begin
            if (out_ready)
                state_nxt = ST_IDLE;
        end

        default: state_nxt = ST_IDLE;
    endcase

    // both > 0, so the bits compare like unsigned integers
    if (tri_valid && tri_hit && (tri_t_hit < best_t)) begin
        best_hit_nxt = 1'b1;
        best_t_nxt   = tri_t_hit;
        best_tri_nxt = tri_tag.tri_id;
    end
end


//---------------scene_mem -> intersection units---------------//

logic [RAM_LATENCY-1:0] node_valid_dly, node_valid_dly_nxt;
logic [RAM_LATENCY-1:0] tri_valid_dly,  tri_valid_dly_nxt;
tri_tag_t               tri_tag_dly [RAM_LATENCY];

assign node_rd_addr = job.addr[NODE_ADDR_W-1:0];
assign tri_rd_addr  = job.addr[TRI_ADDR_W-1:0];

always_ff @(posedge clk) begin
    if (!rst_n) begin
        node_valid_dly <= '0;
        tri_valid_dly  <= '0;
    end else begin
        node_valid_dly <= node_valid_dly_nxt;
        tri_valid_dly  <= tri_valid_dly_nxt;
    end
end

always_ff @(posedge clk) begin
    tri_tag_dly[0] <= '{last: (job.tri_count == 3'd1), tri_id: job.addr};

    for (int i = 1; i < RAM_LATENCY; i++)
        tri_tag_dly[i] <= tri_tag_dly[i-1];
end

always_comb begin
    node_valid_dly_nxt = {node_valid_dly[RAM_LATENCY-2:0], node_test};
    tri_valid_dly_nxt  = {tri_valid_dly[RAM_LATENCY-2:0], tri_test};
end

box4_intersect #(.TAG_W(1)) u_box4 (
    .clk          (clk),
    .rst_n        (rst_n),
    .in_valid     (node_valid_dly[RAM_LATENCY-1]),
    .inv_dir      (ray.inv_dir),
    .org_over_dir (ray.org_over_dir),
    .dir_neg      (ray.dir_neg),
    .t_closest    (best_t),
    .node         (node_rd_data),
    .in_tag       (1'b0),               // one node at a time, no tag needed
    .out_valid    (box_valid),
    .children     (box_children),
    .out_tag      ()
);

tri_intersect #(.TAG_W($bits(tri_tag_t))) u_tri (
    .clk       (clk),
    .rst_n     (rst_n),
    .in_valid  (tri_valid_dly[RAM_LATENCY-1]),
    .origin    (ray.ray.origin),
    .dir       (ray.ray.dir),
    .tri_data  (tri_rd_data),
    .in_tag    (tri_tag_dly[RAM_LATENCY-1]),
    .out_valid (tri_valid),
    .hit       (tri_hit),
    .t         (tri_t_hit),
    .out_tag   (tri_tag)
);


//------------------------output----------------------//

assign out_hit = '{pixel:  ray.ray.pixel,
                   last:   ray.ray.last,
                   hit:    best_hit,
                   t:      best_t,
                   tri_id: best_tri};

endmodule
