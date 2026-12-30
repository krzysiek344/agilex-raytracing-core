/*
    Simple shader for the first image, no lights and no FP
    color = material color * brightness
    brightness depends only on the triangle normal
*/

module shade
    import rt_pkg::*;
#(
    parameter int TRI_ADDR_W = 12
)(
    input  logic clk,
    input  logic rst_n,

    input  hit_t in_hit,
    input  logic in_valid,
    output logic in_ready,

    // scene_mem attribute read port, data after RAM_LATENCY
    output logic [TRI_ADDR_W-1:0] attr_rd_addr,
    input  tri_attr_t             attr_rd_data,

    output hit_t    shadow_hit,
    output rgb565_t shadow_color,
    output logic    shadow_valid,
    input  logic    shadow_ready,

    output px_t  px,
    output logic px_valid,
    input  logic px_ready
);

typedef logic [2:0][7:0] rgb888_t;      // {r, g, b}

localparam rgb888_t SKY_COLOR = 24'h6C7B94;

// materials of the built-in Cornell box, sRGB
localparam int N_MATERIALS = 5;
localparam rgb888_t MATERIAL_COLOR [N_MATERIALS] = '{
    24'hDDDDDD,     // white walls and blocks
    24'hD24141,     // red wall
    24'h61B16C,     // green wall
    24'hFFFFFF,     // lamp
    24'hF3F3F3      // sphere
};

typedef enum logic [2:0] {
    ST_IDLE,
    ST_READ,        // wait for the attributes
    ST_COLOR,
    ST_SHADOW,
    ST_OUT
} state_t;

state_t     state,    state_nxt;
hit_t       hit,      hit_nxt;
logic [1:0] wait_cnt, wait_cnt_nxt;
px_t        px_nxt;


//---------------brightness from the normal---------------//

function automatic logic [15:0] abs_q15(input logic [15:0] v);
    return v[15] ? -v : v;
endfunction

function automatic logic [6:0] brightness(input logic [15:0] normal_u, normal_v);
    logic [15:0] abs_u, abs_v, abs_x, abs_y;

    abs_u = abs_q15(normal_u);
    abs_v = abs_q15(normal_v);

    if (17'(abs_u) + 17'(abs_v) > 17'h8000) begin   // z < 0, this half is folded
        abs_x = 16'h8000 - abs_v;
        abs_y = 16'h8000 - abs_u;
    end else begin
        abs_x = abs_u;
        abs_y = abs_v;
    end

    return 7'((16'h8000 - (abs_x >> 1) - (abs_y >> 2)) >> 9);
endfunction

// color in shadow = 3/4 of the lit color
function automatic rgb565_t in_shadow(input rgb565_t c);
    return '{red:   c.red   - (c.red   >> 2),
             green: c.green - (c.green >> 2),
             blue:  c.blue  - (c.blue  >> 2)};
endfunction



//------------------------control----------------------//

assign in_ready     = (state == ST_IDLE);
assign px_valid     = (state == ST_OUT);

assign shadow_valid = (state == ST_SHADOW);
assign shadow_hit   = hit;
assign shadow_color = px.rgb;

assign attr_rd_addr = hit.tri_id[TRI_ADDR_W-1:0];

always_ff @(posedge clk) begin
    if (!rst_n)
        state <= ST_IDLE;
    else
        state <= state_nxt;
end

always_ff @(posedge clk) begin
    hit      <= hit_nxt;
    wait_cnt <= wait_cnt_nxt;
    px       <= px_nxt;
end

always_comb begin
    state_nxt    = state;
    hit_nxt      = hit;
    wait_cnt_nxt = wait_cnt;

    case (state)
        ST_IDLE: begin
            wait_cnt_nxt = 2'(RAM_LATENCY - 1);
            if (in_valid) begin
                hit_nxt   = in_hit;
                state_nxt = in_hit.ray.any_hit ? ST_COLOR : ST_READ;
            end
        end

        ST_READ: begin
            wait_cnt_nxt = wait_cnt - 1'b1;
            if (wait_cnt == '0)
                state_nxt = ST_COLOR;
        end

        ST_COLOR: begin
            state_nxt = (hit.hit && !hit.ray.any_hit) ? ST_SHADOW : ST_OUT;
        end

        ST_SHADOW: begin
            if (shadow_ready)
                state_nxt = ST_IDLE;
        end

        ST_OUT: begin
            if (px_ready)
                state_nxt = ST_IDLE;
        end

        default: state_nxt = ST_IDLE;
    endcase
end


//------------------------color----------------------//

rgb888_t    material, shaded;
logic [6:0] bright;

// 8 x 7 bit, too small for a DSP block
(* multstyle = "logic" *) logic [2:0][14:0] product;

always_comb begin
    material = '0;                                  // unknown material: black
    if (attr_rd_data.material < 8'(N_MATERIALS))
        material = MATERIAL_COLOR[attr_rd_data.material[2:0]];

    bright = brightness(attr_rd_data.normal_u, attr_rd_data.normal_v);
    for (int i = 0; i < 3; i++) begin
        product[i] = material[i] * bright;
        shaded[i]  = 8'(product[i] >> 6);
    end

    if (!hit.hit)
        shaded = SKY_COLOR;

    px_nxt = px;
    if (state == ST_COLOR) begin
        px_nxt.pixel_cords = hit.ray.pixel;
        px_nxt.rgb         = pack_rgb565(shaded[2], shaded[1], shaded[0]);
        
        if (hit.ray.any_hit)              
            px_nxt.rgb = hit.hit ? in_shadow(hit.ray.color) : hit.ray.color;
    end
end

endmodule
