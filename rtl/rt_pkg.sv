package rt_pkg;

localparam int DISPLAY_WIDTH  = 800;
localparam int DISPLAY_HEIGHT = 600;

localparam int X_W = $clog2(DISPLAY_WIDTH);
localparam int Y_W = $clog2(DISPLAY_HEIGHT);


typedef struct packed {
    logic [4:0] red;
    logic [5:0] green;
    logic [4:0] blue;
} rgb565_t;

typedef struct packed {
    logic [Y_W-1 :0] y;
    logic [X_W-1 :0] x;
    rgb565_t         rgb;
} px_t;

function automatic rgb565_t pack_rgb565 (input logic [7:0] r, g, b);
    return '{red:  r[7:3],
            green: g[7:2],
            blue:  b[7:3]};
endfunction

endpackage
