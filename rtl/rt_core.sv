/*
    Ray tracing core: ray_gen -> ray_prep -> trav_core -> shade -> pixel stream
    v2, pixels of a frame in any order
*/

module rt_core
    import rt_pkg::*;
#(
    parameter int      WIDTH     = DISPLAY_WIDTH,
    parameter int      HEIGHT    = DISPLAY_HEIGHT,
    parameter          SCENE_DIR = "rtl/rt_core/scenes/cornell"
)(
    input  logic        clk,
    input  logic        rst_n,

    input camera_t      cam,
    output logic        frame_done,

    output logic [35:0] px_data,
    output logic        px_valid,
    input  logic        px_ready,
    output logic        px_eop
);

localparam int NODE_DEPTH  = 2048;
localparam int TRI_DEPTH   = 4096;
localparam int NODE_ADDR_W = $clog2(NODE_DEPTH);
localparam int TRI_ADDR_W  = $clog2(TRI_DEPTH);

ray_t      ray;
ray_t      cam_ray;
logic      cam_ray_valid, cam_ray_ready;
ray_t      shadow_ray;
logic      shadow_ray_valid, shadow_ray_ready;
logic      ray_valid, ray_ready;
ray_prep_t prep;
logic      prep_valid, prep_ready;
hit_t      hit;
logic      hit_valid, hit_ready;
hit_t      shadow_hit;
rgb565_t   shadow_color;
logic      shadow_hit_valid, shadow_hit_ready;
px_t       px;

logic [NODE_ADDR_W-1:0] node_rd_addr;
node_t                  node_rd_data;
logic [TRI_ADDR_W-1:0]  tri_rd_addr;
tri_t                   tri_rd_data;
logic [TRI_ADDR_W-1:0]  attr_rd_addr;
tri_attr_t              attr_rd_data;

logic node_test, tri_test, stack_overflow;


//------------------------frame----------------------//
// Rays finish in any order, so the last pixel comes from a counter.
// The next frame starts after the last pixel, so two frames never mix. cam is already new, it changes on frame_done.

localparam int N_PIXELS = WIDTH * HEIGHT;

logic                        frame_active, frame_active_nxt;
logic [$clog2(N_PIXELS)-1:0] px_cnt,       px_cnt_nxt;          // pixels sent
logic                        frame_end;

assign px_eop    = (px_cnt == $bits(px_cnt)'(N_PIXELS - 1));
assign frame_end = px_valid && px_ready && px_eop;

always_ff @(posedge clk) begin
    if (!rst_n) begin
        frame_active <= 1'b0;
        px_cnt       <= '0;
    end else begin
        frame_active <= frame_active_nxt;
        px_cnt       <= px_cnt_nxt;
    end
end

always_comb begin
    frame_active_nxt = !frame_end;

    px_cnt_nxt = px_cnt;
    if (px_valid && px_ready)
        px_cnt_nxt = px_eop ? '0 : px_cnt + 1'b1;
end


//------------------------rays----------------------//

ray_gen u_ray_gen (
    .clk,
    .rst_n,
    .frame_start (!frame_active),
    .frame_done  (frame_done),
    .busy        (),
    .cfg_width   (X_W'(WIDTH)),
    .cfg_height  (Y_W'(HEIGHT)),
    .cam         (cam),
    .ray         (cam_ray),
    .ray_valid   (cam_ray_valid),
    .ray_ready   (cam_ray_ready)
);

shadow_gen u_shadow_gen (
    .clk,
    .rst_n,
    .in_hit    (shadow_hit),
    .in_color  (shadow_color),
    .in_valid  (shadow_hit_valid),
    .in_ready  (shadow_hit_ready),
    .ray       (shadow_ray),
    .ray_valid (shadow_ray_valid),
    .ray_ready (shadow_ray_ready)
);

ray_arb u_ray_arb (
    .clk,
    .rst_n,
    .cam_ray,
    .cam_valid    (cam_ray_valid),
    .cam_ready    (cam_ray_ready),
    .shadow_ray,
    .shadow_valid (shadow_ray_valid),
    .shadow_ready (shadow_ray_ready),
    .out_ray      (ray),
    .out_valid    (ray_valid),
    .out_ready    (ray_ready),
    .px_done      (px_valid && px_ready)
);


ray_prep u_ray_prep (
    .clk,
    .rst_n,
    .in_ray    (ray),
    .in_valid  (ray_valid),
    .in_ready  (ray_ready),
    .out_ray   (prep),
    .out_valid (prep_valid),
    .out_ready (prep_ready)
);


//------------------------traversal----------------------//

trav_core #(
    .NODE_ADDR_W (NODE_ADDR_W),
    .TRI_ADDR_W  (TRI_ADDR_W)
) u_trav_core (
    .clk,
    .rst_n,
    .in_ray    (prep),
    .in_valid  (prep_valid),
    .in_ready  (prep_ready),
    .out_hit   (hit),
    .out_valid (hit_valid),
    .out_ready (hit_ready),
    .node_rd_addr,
    .node_rd_data,
    .tri_rd_addr,
    .tri_rd_data,
    .node_test,
    .tri_test,
    .stack_overflow
);

scene_mem #(
    .NODE_DEPTH (NODE_DEPTH),
    .TRI_DEPTH  (TRI_DEPTH),
    .SCENE_DIR  (SCENE_DIR)
) u_scene_mem (
    .clk,
    .node_rd_addr,
    .node_rd_data,
    .tri_rd_addr,
    .tri_rd_data,
    .attr_rd_addr,
    .attr_rd_data,
    // no scene loader yet, the scene comes from the .hex files
    .node_wr_en   (1'b0),
    .node_wr_addr ('0),
    .node_wr_data ('0),
    .tri_wr_en    (1'b0),
    .tri_wr_addr  ('0),
    .tri_wr_data  ('0),
    .attr_wr_en   (1'b0),
    .attr_wr_addr ('0),
    .attr_wr_data ('0)
);


//------------------------color----------------------//

shade #(
    .TRI_ADDR_W (TRI_ADDR_W)
) u_shade (
    .clk,
    .rst_n,
    .in_hit   (hit),
    .in_valid (hit_valid),
    .in_ready (hit_ready),
    .attr_rd_addr,
    .attr_rd_data,
    .px,
    .shadow_hit,
    .shadow_color,
    .shadow_valid (shadow_hit_valid),
    .shadow_ready (shadow_hit_ready),
    .px_valid,
    .px_ready
);

assign px_data = px;


//---------------performance counters, for Signal Tap---------------//

typedef struct packed {
    logic [31:0] cycles;
    logic [31:0] node_tests;
    logic [31:0] tri_tests;
    logic [31:0] px_stalls;     
} counters_t;

counters_t count,     count_nxt;                 
counters_t count_sum;                           

(* noprune *) counters_t DEBUG_last_frame;     
(* noprune *) logic      DEBUG_stack_overflow;
counters_t               DEBUG_last_frame_nxt;

always_ff @(posedge clk) begin
    if (!rst_n) begin
        count                <= '0;
        DEBUG_last_frame     <= '0;
        DEBUG_stack_overflow <= 1'b0;
    end else begin
        count                <= count_nxt;
        DEBUG_last_frame     <= DEBUG_last_frame_nxt;
        DEBUG_stack_overflow <= stack_overflow;
    end
end

always_comb begin
    count_sum.cycles     = count.cycles     + 1'b1;
    count_sum.node_tests = count.node_tests + 32'(node_test);
    count_sum.tri_tests  = count.tri_tests  + 32'(tri_test);
    count_sum.px_stalls  = count.px_stalls  + 32'(px_valid && !px_ready);

    count_nxt            = frame_end ? '0 : count_sum;
    DEBUG_last_frame_nxt = frame_end ? count_sum : DEBUG_last_frame;
end

endmodule
