package rt_pkg;

// Display params
localparam int DISPLAY_WIDTH  = 800;
localparam int DISPLAY_HEIGHT = 600;

localparam int X_W = $clog2(DISPLAY_WIDTH);
localparam int Y_W = $clog2(DISPLAY_HEIGHT);

// fp32 primitives params
localparam int FMA_LATENCY = 5;
localparam int RCP_LATENCY = 16;
localparam int RSQRT_LATENCY = 11;

typedef logic [31:0] fp32_t;

localparam fp32_t D_EPS        = 32'h2B80_0000;  // 2^-40
localparam fp32_t EDGE_EPS     = 32'h3700_0000;  // 2^-17
localparam fp32_t ONE_PLUS_EPS = 32'h3F80_0040;  // 1 + 2^-17


//----------specific typedefs-------------//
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
    logic     any_hit;
    rgb565_t    color;
    vec3_t    origin;
    vec3_t    dir;
} ray_t;

typedef struct packed {
    ray_t       ray;
    vec3_t      inv_dir;        // 1 / dir
    vec3_t      org_over_dir;   // -origin / dir
    logic [2:0] dir_neg;        // {x, y, z}
} ray_prep_t;

typedef struct packed {
    logic [1:0]       k;      // dominant axis of the normal: 0:x; 1:y; 2:z
    logic [8:0][31:0] m;      // transf. matrix:   rows u, v, z = m[2:0], m[5:3], m[8:6]
} tri_t;

typedef struct packed {
    logic [15:0] normal_v;    // octahedral normal, signed Q1.15
    logic [15:0] normal_u;
    logic [7:0]  material;
} tri_attr_t;


localparam camera_t CAM_DEFAULT = '{
    origin: {32'h4059999A, 32'h3F800000, 32'h00000000},   // (0, 1, 3.4)
    dir0:   {32'hBF800000, 32'h3EBA0ACC, 32'hBEF828E6},   // (-0.484687, 0.363364, -1)
    dx:     {32'h00000000, 32'h80000000, 32'h3A9F0562},   // (0.00121323, -0, 0)
    dy:     {32'h80000000, 32'hBA9F0562, 32'h80000000}    // (-0, -0.00121323, -0)
};

// point light just under the lamp (0, 1.875, 0.25)
localparam vec3_t LIGHT_POS = {32'h3E80_0000, 32'h3FF0_0000, 32'h0000_0000};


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


localparam logic [1:0] CHILD_EMPTY = 2'd0;
localparam logic [1:0] CHILD_NODE  = 2'd1;
localparam logic [1:0] CHILD_LEAF  = 2'd2;

typedef struct packed {
    logic [1:0] kind;       // CHILD_*
    logic [2:0] unused;
    logic [2:0] tri_count;  
} child_meta_t;

typedef struct packed {
    logic [23:0]                unused;
    logic [15:0]                tri_base;   // first triangle of the first leaf child
    logic [15:0]                node_base;  // address of the first node child
    child_meta_t [3:0]          meta;
    logic [3:0][2:0][1:0][7:0]  q;          // [child][axis][0 lo, 1 hi]
    logic [2:0][7:0]            e;          // signed, plane = p + q * 2^e
    vec3_t                      p;          // node box corner
} node_t;

typedef struct packed {
    logic        hit;
    logic        leaf;       // 0: addr = node, 1: addr = first triangle
    logic [2:0]  tri_count;
    logic [15:0] addr;
    fp32_t       t_near;     // >= 0
} child_hit_t;

localparam fp32_t FP_INF = 32'h7F80_0000;

localparam int RAM_LATENCY       = 2;    // ram_prim read latency
localparam int TRAV_STACK_DEPTH  = 16;   // in py model 10

typedef struct packed {
    ray_t        ray;
    logic        hit;
    fp32_t       t;          
    logic [15:0] tri_id;    
} hit_t;

//----------trav_core-------------//
localparam int    TRAV_SLOTS    = 64;               // rays in the core at the same time, power of 2
localparam fp32_t ANY_HIT_T_MAX = 32'h3F7F_C000;    // 1 - 2^-10  

typedef logic [$clog2(TRAV_SLOTS)-1:0] slot_t;

// next thing to test for a ray
typedef struct packed {
    logic        leaf;          // 0: addr = node, 1: addr = first triangle
    logic [2:0]  tri_count;     // 1..4 for a leaf
    logic [15:0] addr;
} trav_job_t;

typedef struct packed {
    logic [19:0] t_near;        // upper bits of FP32, never larger than the full value
    trav_job_t   job;
} stack_entry_t;

// finished node test
typedef struct packed {
    slot_t              slot;
    logic [2:0]         count;      // 0..4 children hit
    stack_entry_t [3:0] children;   // nearest first
} box_done_t;

// finished leaf, all its triangles together
typedef struct packed {
    slot_t       slot;
    logic        any_hit;       // shadow ray: any hit with t < 1 ends it
    logic        hit;
    fp32_t       t;             // nearest hit in the leaf
    logic [15:0] tri_id;
} leaf_done_t;

typedef struct packed {
    logic        hit;
    fp32_t       t;             // t and tri_id valid only when hit = 1
    logic [15:0] tri_id;
} best_hit_t;

// a < b for any signs (not for NaN), here -0 < +0
function automatic logic fp_lt(input fp32_t a, b);
    fp32_t key_a, key_b;   

    key_a = a[31] ? ~a : (a ^ 32'h8000_0000);
    key_b = b[31] ? ~b : (b ^ 32'h8000_0000);
    return key_a < key_b;
endfunction

function automatic fp32_t fp_min(input fp32_t a, b);
    return fp_lt(a, b) ? a : b;
endfunction

function automatic fp32_t fp_max(input fp32_t a, b);
    return fp_lt(a, b) ? b : a;
endfunction

endpackage
