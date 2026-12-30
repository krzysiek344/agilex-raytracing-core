/*
TODO
*/

module shadow_gen
    import rt_pkg::*;
(
    input  logic    clk,
    input  logic    rst_n,

    input  hit_t    in_hit,         // camera ray that hit something
    input  rgb565_t in_color,       // color of the point when it is lit
    input  logic    in_valid,
    output logic    in_ready,

    output ray_t    ray,
    output logic    ray_valid,
    input  logic    ray_ready
);

localparam int    LATENCY = 2 * FMA_LATENCY;
localparam fp32_t FP_ONE  = 32'h3F80_0000;

typedef struct packed {
    px_cord_t pixel;
    rgb565_t  color;
} tag_t;

logic  enable;                      // pipeline moves one step
vec3_t point, dir;
logic  point_valid [3];
logic  dir_valid   [3];

assign enable   = ray_ready || !ray_valid;
assign in_ready = enable;


//------------------------pixel and color----------------------//

tag_t tag_dly     [LATENCY];
tag_t tag_dly_nxt [LATENCY];

always_ff @(posedge clk)
    tag_dly <= tag_dly_nxt;

always_comb begin
    tag_dly_nxt = tag_dly;
    if (enable) begin
        tag_dly_nxt[0] = '{pixel: in_hit.ray.pixel, color: in_color};
        for (int i = 1; i < LATENCY; i++)
            tag_dly_nxt[i] = tag_dly[i-1];
    end
end


//------------------------point and direction----------------------//

for (genvar a = 0; a < 3; a++) begin : g_axis
    fp_fma u_fma_point (
        .clk       (clk),
        .rst_n     (rst_n),
        .enable    (enable),
        .in_valid  (in_valid),
        .a         (in_hit.t),
        .b         (in_hit.ray.dir[a]),
        .c         (in_hit.ray.origin[a]),
        .out_valid (point_valid[a]),
        .out_data  (point[a])
    );

    fp_fma u_fma_dir (
        .clk       (clk),
        .rst_n     (rst_n),
        .enable    (enable),
        .in_valid  (point_valid[a]),
        .a         (point[a]),
        .b         (FP_ONE),
        .c         (LIGHT_POS[a] ^ 32'h8000_0000),      // -light
        .out_valid (dir_valid[a]),
        .out_data  (dir[a])
    );
end


//------------------------output----------------------//

assign ray_valid = dir_valid[AXIS_X];
assign ray       = '{pixel:   tag_dly[LATENCY-1].pixel,
                     last:    1'b0,
                     any_hit: 1'b1,
                     color:   tag_dly[LATENCY-1].color,
                     origin:  LIGHT_POS,
                     dir:     dir};

endmodule
