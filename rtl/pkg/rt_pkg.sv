package rt_pkg;

localparam int DISPLAY_WIDTH  = 800;
localparam int DISPLAY_HEIGHT = 600;

localparam int X_W = $clog2(DISPLAY_WIDTH);
localparam int Y_W = $clog2(DISPLAY_HEIGHT);

localparam int FMA_LATENCY = 5;
localparam int RCP_LATENCY = 16;
localparam int RSQRT_LATENCY = 11;

typedef logic [31:0] fp32_t;

localparam fp32_t D_EPS = 32'h2B80_0000;  // 2^-40


typedef logic [2:0][31:0] vec3_t;
localparam int AXIS_X = 0;
localparam int AXIS_Y = 1;
localparam int AXIS_Z = 2;


typedef struct packed {
    logic [4:0] red;
    logic [5:0] green;
    logic [4:0] blue;
} rgb565_t;

typedef struct packed {
    logic [Y_W-1:0] y;
    logic [X_W-1:0] x;
} px_cord_t;

typedef struct packed {
    px_cord_t  pixel_cords;           
    rgb565_t rgb;
} px_t;

typedef struct packed {
    vec3_t origin;
    vec3_t dir0;
    vec3_t dx;
    vec3_t dy;
} camera_t;

typedef struct packed {
    px_cord_t pixel;
    logic     last;
    vec3_t    origin;
    vec3_t    dir;
} ray_t;

typedef struct packed {
    ray_t       ray;
    vec3_t      inv_dir;        // 1 / dir
    vec3_t      org_over_dir;   // -origin / dir
    logic [2:0] dir_neg;        // {x, y, z}
} ray_prep_t;


localparam camera_t CAM_DEFAULT = '{
    origin: {32'h4059999A, 32'h3F800000, 32'h00000000},   // (0, 1, 3.4)
    dir0:   {32'hBF800000, 32'h3EBA0ACC, 32'hBEF828E6},   // (-0.484687, 0.363364, -1)
    dx:     {32'h00000000, 32'h80000000, 32'h3A9F0562},   // (0.00121323, -0, 0)
    dy:     {32'h80000000, 32'hBA9F0562, 32'h80000000}    // (-0, -0.00121323, -0)
};


function automatic rgb565_t pack_rgb565 (input logic [7:0] r, g, b);
    return '{red:  r[7:3],
            green: g[7:2],
            blue:  b[7:3]};
endfunction

function automatic fp32_t uint_to_fp32(input logic [15:0] v);
    int          msb;
    logic [23:0] shifted;

    if (v == '0)
        return 32'h0000_0000;

    msb = 0;
    for (int i = 0; i < 16; i++)
        if (v[i]) msb = i;

    shifted = 24'(v) << (23 - msb);
    return {1'b0, 8'(127 + msb), shifted[22:0]};
endfunction

endpackage
