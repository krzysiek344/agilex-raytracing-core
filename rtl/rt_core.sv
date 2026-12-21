/*
    ray gen only
*/

module rt_core
    import rt_pkg::*;
(
    input  logic        clk,
    input  logic        rst_n,

    output logic [35:0] px_data,
    output logic        px_valid,
    input  logic        px_ready,
    output logic        px_eop
);

    ray_t ray;
    logic ray_valid, ray_ready;
    logic busy, frame_done;
    px_t  px;


    function automatic logic [7:0] fp32_to_u8(input fp32_t v);
        logic [7:0] e;
        logic [8:0] mag;                    
        logic [7:0] half;                 

        e = v[30:23];
        if (e >= 8'd127)
            mag = 9'd256;                 
        else if (e < 8'd119)
            mag = '0;                    
        else
            mag = {1'b1, v[22:15]} >> (8'd127 - e);

        half = 8'(mag >> 1);
        if (v[31])
            return 8'(9'd128 - half);
        else
            return (half == 8'd128) ? 8'd255 : 8'(9'd128 + half);
    endfunction

    ray_gen u_ray_gen (
        .clk,
        .rst_n,
        .frame_start (1'b1),                
        .frame_done,
        .busy,
        .cfg_width   (X_W'(DISPLAY_WIDTH)),
        .cfg_height  (Y_W'(DISPLAY_HEIGHT)),
        .cam         (CAM_DEFAULT),
        .ray,
        .ray_valid,
        .ray_ready
    );

    assign px.pixel_cords = ray.pixel;
    assign px.rgb         = pack_rgb565(fp32_to_u8(ray.dir[AXIS_X]),
                                        fp32_to_u8(ray.dir[AXIS_Y]),
                                        fp32_to_u8(ray.dir[AXIS_Z]));

    assign px_data   = px;
    assign px_valid  = ray_valid;
    assign px_eop    = ray.last;
    assign ray_ready = px_ready;

endmodule