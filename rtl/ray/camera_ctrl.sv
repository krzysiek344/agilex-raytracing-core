module camera_ctrl
    import rt_pkg::*;
(
    input  logic       clk,
    input  logic       rst_n,
    input  logic [1:0] turn,      
    input  logic [1:0] move,
    input  logic       frame_done,
    output camera_t    cam
);

localparam logic [3:0] MIDDLE = 4'd4;  
localparam logic [3:0] LAST   = 4'd8;

localparam fp32_t POS_X [9] = '{
    32'hBF4CCCCD, 32'hBF19999A, 32'hBECCCCCD, 32'hBE4CCCCD, 32'h00000000,
    32'h3E4CCCCD, 32'h3ECCCCCD, 32'h3F19999A, 32'h3F4CCCCD
};

typedef struct packed {
    fp32_t dir0_x, dir0_z, dx_x, dx_z;
} angle_t;

localparam angle_t ANGLE [9] = '{
    '{32'hBF4C2773, 32'hBF461F9D, 32'h3A956E4E, 32'hB9D98DB7},   // -20
    '{32'hBF3A1C11, 32'hBF5729AC, 32'h3A999A3E, 32'hB9A4A174},   // -15
    '{32'hBF26A615, 32'hBF669086, 32'h3A9C9AEA, 32'hB95CE8E1},   // -10
    '{32'hBF11EB6A, 32'hBF743629, 32'h3A9E6A78, 32'hB8DDC0E7},   //  -5
    '{32'hBEF828E6, 32'hBF800000, 32'h3A9F0562, 32'h00000000},   //   0
    '{32'hBECA9779, 32'hBF84EB89, 32'h3A9E6A78, 32'h38DDC0E7},   //   5
    '{32'hBE9B7B56, 32'hBF88D41A, 32'h3A9C9AEA, 32'h395CE8E1},   //  10
    '{32'hBE56608C, 32'hBF8BB214, 32'h3A999A3E, 32'h39A4A174},   //  15
    '{32'hBDE8517E, 32'hBF8D7FE3, 32'h3A956E4E, 32'h39D98DB7}    //  20
};

function automatic logic [3:0] step(input logic [3:0] idx, input logic [1:0] btn);
    if (btn == 2'b10 && idx != '0)   return idx - 1'b1;
    if (btn == 2'b01 && idx != LAST) return idx + 1'b1;
    return idx;
endfunction


logic [3:0] btn_s1, btn_s2;             
logic [3:0] pressed, pressed_nxt;      
logic [3:0] angle,   angle_nxt;
logic [3:0] pos,     pos_nxt;

always_ff @(posedge clk) begin
    btn_s1 <= {turn, move};
    btn_s2 <= btn_s1;

    if (!rst_n) begin
        pressed <= '0;
        angle   <= MIDDLE;
        pos     <= MIDDLE;
    end else begin
        pressed <= pressed_nxt;
        angle   <= angle_nxt;
        pos     <= pos_nxt;
    end
end

always_comb begin
    pressed_nxt = pressed | btn_s2;
    angle_nxt   = angle;
    pos_nxt     = pos;

    if (frame_done) begin
        pressed_nxt = '0;
        angle_nxt   = step(angle, pressed[3:2]);
        pos_nxt     = step(pos,   pressed[1:0]);
    end

    cam                = CAM_DEFAULT;
    cam.origin[AXIS_X] = POS_X[pos];
    cam.dir0[AXIS_X]   = ANGLE[angle].dir0_x;
    cam.dir0[AXIS_Z]   = ANGLE[angle].dir0_z;
    cam.dx[AXIS_X]     = ANGLE[angle].dx_x;
    cam.dx[AXIS_Z]     = ANGLE[angle].dx_z;
end

endmodule

