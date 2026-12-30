module trav_core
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

    output hit_t out_hit,           // t and tri_id valid only when hit = 1
    output logic out_valid,
    input  logic out_ready,

    // scene_mem read ports, data after RAM_LATENCY = 2
    output logic [NODE_ADDR_W-1:0] node_rd_addr,
    input  node_t                  node_rd_data,
    output logic [TRI_ADDR_W-1:0]  tri_rd_addr,
    input  tri_t                   tri_rd_data,

    // status
    output logic node_test,         // 1 cycle per node test
    output logic tri_test,          // 1 cycle per triangle test
    output logic stack_overflow     // stays 1 until reset, the image may have wrong pixels
);

localparam int SLOT_W = $bits(slot_t);

typedef struct packed {
    slot_t     slot;
    best_hit_t best;
} ray_result_t;

typedef struct packed {
    px_cord_t pixel;
    logic     last;
} ray_info_t;


logic in_handshake;
logic out_handshake;

slot_t      next_slot;              // trav_ctrl output
logic       job_valid, ray_done;
trav_job_t  job;
best_hit_t  ray_best;
logic       init_done;

ray_result_t result;                // out_queue output


//------------------------free slots----------------------//
// after reset all slots go to the queue, one per cycle   //

logic [SLOT_W:0] fill_cnt, fill_cnt_nxt;    // MSB = done
logic            fill_done;
slot_t           free_slot;
logic            free_valid;

assign fill_done     = fill_cnt[SLOT_W];
assign in_handshake  = in_valid && in_ready;
assign out_handshake = out_valid && out_ready;

// node_unit has one input, trav_ctrl goes first
assign in_ready = init_done && fill_done && free_valid && !(job_valid && !job.leaf);

always_ff @(posedge clk) begin
    if (!rst_n)
        fill_cnt <= '0;
    else
        fill_cnt <= fill_cnt_nxt;
end

always_comb
    fill_cnt_nxt = fill_done ? fill_cnt : fill_cnt + 1'b1;

fifo_sync #(.WIDTH (SLOT_W), .DEPTH (TRAV_SLOTS)) u_free_queue (
    .clk,
    .rst_n,
    .in_data   (fill_done ? result.slot : fill_cnt[SLOT_W-1:0]),
    .in_valid  (!fill_done || out_handshake),
    .in_ready  (),
    .out_data  (free_slot),
    .out_valid (free_valid),
    .out_ready (in_handshake)
);


//------------------------node and leaf tests----------------------//

slot_t       node_slot;
logic [15:0] node_addr;

slot_t      best_rd_slot;
best_hit_t  best_rd;

box_done_t  box_done;
logic       box_done_valid, box_done_ready;
leaf_done_t leaf_done;
logic       leaf_done_valid, leaf_done_ready;

always_comb begin
    node_slot = next_slot;
    node_addr = job.addr;
    if (in_handshake) begin             // new ray starts at the root
        node_slot = free_slot;
        node_addr = '0;
    end
end

node_unit #(.ADDR_W (NODE_ADDR_W)) u_node_unit (
    .clk,
    .rst_n,
    .ray_wr_en   (in_handshake),
    .ray_wr_slot (free_slot),
    .ray_wr_data (in_ray),
    .in_slot     (node_slot),
    .in_addr     (node_addr),
    .in_valid    (in_handshake || (job_valid && !job.leaf)),
    .best_rd_slot,
    .best_rd,
    .rd_addr     (node_rd_addr),
    .rd_data     (node_rd_data),
    .done        (box_done),
    .done_valid  (box_done_valid),
    .done_ready  (box_done_ready),
    .node_test
);

leaf_unit #(.ADDR_W (TRI_ADDR_W)) u_leaf_unit (
    .clk,
    .rst_n,
    .ray_wr_en   (in_handshake),
    .ray_wr_slot (free_slot),
    .ray_wr_data (in_ray),
    .in_slot     (next_slot),
    .in_job      (job),
    .in_valid    (job_valid && job.leaf),
    .rd_addr     (tri_rd_addr),
    .rd_data     (tri_rd_data),
    .done        (leaf_done),
    .done_valid  (leaf_done_valid),
    .done_ready  (leaf_done_ready),
    .tri_test
);


//------------------------next job----------------------//

trav_ctrl u_trav_ctrl (
    .clk,
    .rst_n,
    .init_done,
    .box_done,
    .box_valid    (box_done_valid),
    .box_ready    (box_done_ready),
    .leaf_done,
    .leaf_valid   (leaf_done_valid),
    .leaf_ready   (leaf_done_ready),
    .out_slot     (next_slot),
    .job_valid,
    .job,
    .ray_done,
    .ray_best,
    .best_rd_slot,
    .best_rd,
    .stack_overflow
);


//------------------------output----------------------//

// build this memory from MLAB
(* ramstyle = "MLAB, no_rw_check" *)
ray_info_t ray_info_mem [TRAV_SLOTS];

always_ff @(posedge clk) begin
    if (in_handshake)
        ray_info_mem[free_slot] <= '{pixel: in_ray.ray.pixel, last: in_ray.ray.last};
end

fifo_sync #(.WIDTH ($bits(ray_result_t)), .DEPTH (TRAV_SLOTS)) u_out_queue (
    .clk,
    .rst_n,
    .in_data   ({next_slot, ray_best}),
    .in_valid  (ray_done),
    .in_ready  (),
    .out_data  (result),
    .out_valid (out_valid),
    .out_ready (out_ready)
);

assign out_hit = '{pixel:  ray_info_mem[result.slot].pixel,
                   last:   ray_info_mem[result.slot].last,
                   hit:    result.best.hit,
                   t:      result.best.t,
                   tri_id: result.best.tri_id};

endmodule
