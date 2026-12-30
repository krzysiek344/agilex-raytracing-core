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

localparam logic [5:0] MIDDLE = 6'd20;  
localparam logic [5:0] LAST   = 6'd40;
localparam logic [3:0] HOLD   = 4'd10;

localparam logic [5:0] MIDDLE = 6'd20;
localparam logic [5:0] LAST   = 6'd40;
localparam logic [3:0] HOLD   = 4'd10;    


localparam fp32_t POS_X [41] = '{
    32'hBF4CCCCD, 32'hBF428F5C, 32'hBF3851EC, 32'hBF2E147B, 32'hBF23D70A,
    32'hBF19999A, 32'hBF0F5C29, 32'hBF051EB8, 32'hBEF5C28F, 32'hBEE147AE,
    32'hBECCCCCD, 32'hBEB851EC, 32'hBEA3D70A, 32'hBE8F5C29, 32'hBE75C28F,
    32'hBE4CCCCD, 32'hBE23D70A, 32'hBDF5C28F, 32'hBDA3D70A, 32'hBD23D70A,
    32'h00000000, 32'h3D23D70A, 32'h3DA3D70A, 32'h3DF5C28F, 32'h3E23D70A,
    32'h3E4CCCCD, 32'h3E75C28F, 32'h3E8F5C29, 32'h3EA3D70A, 32'h3EB851EC,
    32'h3ECCCCCD, 32'h3EE147AE, 32'h3EF5C28F, 32'h3F051EB8, 32'h3F0F5C29,
    32'h3F19999A, 32'h3F23D70A, 32'h3F2E147B, 32'h3F3851EC, 32'h3F428F5C,
    32'h3F4CCCCD
};

typedef struct packed {
    fp32_t dir0_x, dir0_z, dx_x, dx_z;
} angle_t;

localparam angle_t ANGLE [41] = '{
    '{32'hBF4C2773, 32'hBF461F9D, 32'h3A956E4E, 32'hB9D98DB7},   // -20
    '{32'hBF48AA50, 32'hBF49A803, 32'h3A965B7A, 32'hB9CF16B7},   // -19
    '{32'hBF451D86, 32'hBF4D20AF, 32'h3A973CEC, 32'hB9C48F90},   // -18
    '{32'hBF41815E, 32'hBF50895D, 32'h3A981293, 32'hB9B9F916},   // -17
    '{32'hBF3DD61E, 32'hBF53E1C7, 32'h3A98DC5F, 32'hB9AF541B},   // -16
    '{32'hBF3A1C11, 32'hBF5729AC, 32'h3A999A3E, 32'hB9A4A174},   // -15
    '{32'hBF365381, 32'hBF5A60C9, 32'h3A9A4C24, 32'hB999E1F7},   // -14
    '{32'hBF327CB8, 32'hBF5D86DF, 32'h3A9AF201, 32'hB98F1679},   // -13
    '{32'hBF2E9805, 32'hBF609BAE, 32'h3A9B8BC9, 32'hB9843FD3},   // -12
    '{32'hBF2AA5B4, 32'hBF639EFA, 32'h3A9C1970, 32'hB972BDBB},   // -11
    '{32'hBF26A615, 32'hBF669086, 32'h3A9C9AEA, 32'hB95CE8E1},   // -10
    '{32'hBF229977, 32'hBF697017, 32'h3A9D102E, 32'hB94702CD},   //  -9
    '{32'hBF1E802B, 32'hBF6C3D74, 32'h3A9D7933, 32'hB9310D35},   //  -8
    '{32'hBF1A5A83, 32'hBF6EF864, 32'h3A9DD5F1, 32'hB91B09CE},   //  -7
    '{32'hBF1628D1, 32'hBF71A0B3, 32'h3A9E265F, 32'hB904FA50},   //  -6
    '{32'hBF11EB6A, 32'hBF743629, 32'h3A9E6A78, 32'hB8DDC0E7},   //  -5
    '{32'hBF0DA2A2, 32'hBF76B895, 32'h3A9EA237, 32'hB8B17BE3},   //  -4
    '{32'hBF094ECE, 32'hBF7927C3, 32'h3A9ECD97, 32'hB8852908},   //  -3
    '{32'hBF04F046, 32'hBF7B8384, 32'h3A9EEC95, 32'hB8319795},   //  -2
    '{32'hBF00875F, 32'hBF7DCBA7, 32'h3A9EFF2E, 32'hB7B19E82},   //  -1
    '{32'hBEF828E6, 32'hBF800000, 32'h3A9F0562, 32'h00000000},   //   0
    '{32'hBEEF2FB3, 32'hBF811031, 32'h3A9EFF2E, 32'h37B19E82},   //   1
    '{32'hBEE623DA, 32'hBF821652, 32'h3A9EEC95, 32'h38319795},   //   2
    '{32'hBEDD060E, 32'hBF83124E, 32'h3A9ECD97, 32'h38852908},   //   3
    '{32'hBED3D706, 32'hBF840411, 32'h3A9EA237, 32'h38B17BE3},   //   4
    '{32'hBECA9779, 32'hBF84EB89, 32'h3A9E6A78, 32'h38DDC0E7},   //   5
    '{32'hBEC14820, 32'hBF85C8A3, 32'h3A9E265F, 32'h3904FA50},   //   6
    '{32'hBEB7E9B4, 32'hBF869B4F, 32'h3A9DD5F1, 32'h391B09CE},   //   7
    '{32'hBEAE7CF1, 32'hBF87637C, 32'h3A9D7933, 32'h39310D35},   //   8
    '{32'hBEA50293, 32'hBF882119, 32'h3A9D102E, 32'h394702CD},   //   9
    '{32'hBE9B7B56, 32'hBF88D41A, 32'h3A9C9AEA, 32'h395CE8E1},   //  10
    '{32'hBE91E7FA, 32'hBF897C6E, 32'h3A9C1970, 32'h3972BDBB},   //  11
    '{32'hBE88493D, 32'hBF8A1A0A, 32'h3A9B8BC9, 32'h39843FD3},   //  12
    '{32'hBE7D3FBF, 32'hBF8AACE2, 32'h3A9AF201, 32'h398F1679},   //  13
    '{32'hBE69D943, 32'hBF8B34E9, 32'h3A9A4C24, 32'h3999E1F7},   //  14
    '{32'hBE56608C, 32'hBF8BB214, 32'h3A999A3E, 32'h39A4A174},   //  15
    '{32'hBE42D71D, 32'hBF8C245C, 32'h3A98DC5F, 32'h39AF541B},   //  16
    '{32'hBE2F3E7D, 32'hBF8C8BB5, 32'h3A981293, 32'h39B9F916},   //  17
    '{32'hBE1B9832, 32'hBF8CE819, 32'h3A973CEC, 32'h39C48F90},   //  18
    '{32'hBE07E5C5, 32'hBF8D3980, 32'h3A965B7A, 32'h39CF16B7},   //  19
    '{32'hBDE8517E, 32'hBF8D7FE3, 32'h3A956E4E, 32'h39D98DB7}    //  20
};

function automatic logic [5:0] step(input logic [5:0] idx, input logic [1:0] btn);
    if (btn == 2'b10 && idx != '0)   return idx - 1'b1;
    if (btn == 2'b01 && idx != LAST) return idx + 1'b1;
    return idx;
endfunction


logic [3:0] btn_s1, btn_s2;             
logic [3:0] pressed, pressed_nxt;      

logic [3:0] held,    held_nxt;          
logic [5:0] angle,   angle_nxt;
logic [5:0] pos,     pos_nxt;

always_ff @(posedge clk) begin
    btn_s1 <= {turn, move};
    btn_s2 <= btn_s1;

    if (!rst_n) begin
        pressed <= '0;
        angle   <= MIDDLE;
        pos     <= MIDDLE;
        held    <= '0;
    end else begin
        pressed <= pressed_nxt;
        angle   <= angle_nxt;
        pos     <= pos_nxt;
        held    <= held_nxt;
    end
end

always_comb begin
    pressed_nxt = pressed | btn_s2;
    angle_nxt   = angle;
    pos_nxt     = pos;
    held_nxt    = held;

    if (frame_done) begin
        pressed_nxt = '0;

        if (pressed == '0)
            held_nxt = '0;
        else if (held != HOLD)
            held_nxt = held + 1'b1;

        if (held == '0 || held == HOLD) begin
            angle_nxt = step(angle, pressed[3:2]);
            pos_nxt   = step(pos,   pressed[1:0]);
        end
    end

    cam                = CAM_DEFAULT;
    cam.origin[AXIS_X] = POS_X[pos];
    cam.dir0[AXIS_X]   = ANGLE[angle].dir0_x;
    cam.dir0[AXIS_Z]   = ANGLE[angle].dir0_z;
    cam.dx[AXIS_X]     = ANGLE[angle].dx_x;
    cam.dx[AXIS_Z]     = ANGLE[angle].dx_z;
end

endmodule

