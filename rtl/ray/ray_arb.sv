/*
    handling which ray should be pushed to next stage
    TODO
*/

module ray_arb
    import rt_pkg::*;
(
    input  logic clk,
    input  logic rst_n,

    input  ray_t cam_ray,
    input  logic cam_valid,
    output logic cam_ready,

    input  ray_t shadow_ray,
    input  logic shadow_valid,
    output logic shadow_ready,

    output ray_t out_ray,
    output logic out_valid,
    input  logic out_ready,

    input  logic px_done            // one pixel left the loop
);

logic [$clog2(TRAV_SLOTS):0] px_in_loop, px_in_loop_nxt;
logic                        loop_full;
logic                        cam_handshake;

assign loop_full     = (px_in_loop == $bits(px_in_loop)'(TRAV_SLOTS));
assign cam_handshake = cam_valid && cam_ready;

assign shadow_ready = out_ready;
assign cam_ready    = out_ready && !shadow_valid && !loop_full;
assign out_valid    = shadow_valid || (cam_valid && !loop_full);
assign out_ray      = shadow_valid ? shadow_ray : cam_ray;

always_ff @(posedge clk) begin
    if (!rst_n)
        px_in_loop <= '0;
    else
        px_in_loop <= px_in_loop_nxt;
end

always_comb begin
    px_in_loop_nxt = px_in_loop;

    case ({cam_handshake, px_done})
        2'b10:   px_in_loop_nxt = px_in_loop + 1'b1;
        2'b01:   px_in_loop_nxt = px_in_loop - 1'b1;
        default: ;
    endcase
end

endmodule
