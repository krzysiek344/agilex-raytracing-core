/*
    Camera ray generator.

*/

module ray_gen
    import rt_pkg::*;
(
    input  logic           clk,
    input  logic           rst_n,

    // frame control
    input  logic           frame_start,         // accepted only when idle
    output logic           frame_done,          // 1-cycle pulse
    output logic           busy,

    // configuration, sampled at frame_start
    input  logic [X_W-1:0] cfg_width,
    input  logic [Y_W-1:0] cfg_height,
    input  camera_t        cam,

    // output ray stream
    output ray_t           ray,
    output logic           ray_valid,
    input  logic           ray_ready
);

    typedef enum logic [1:0] {
        ST_IDLE,
        ST_RUN,                                 // issuing rays
        ST_DRAIN                                // all rays issued, waiting for the last one to leave
    } state_t;

    // pixel identity, travels next to the FP data
    typedef struct packed {
        px_cord_t pixel;
        logic     last;
    } ray_tag_t;



    // Flow control

    logic enable;                               // pipeline moves one step
    logic pop;                                  // consumer takes ray

    assign pop    = ray_valid && ray_ready;
    assign enable = ray_ready || !ray_valid;



    // S0: frame control and pixel counter

    state_t         state,      state_nxt;
    logic [X_W-1:0] x,          x_nxt;
    logic [Y_W-1:0] y,          y_nxt;
    logic [X_W-1:0] last_x,     last_x_nxt;
    logic [Y_W-1:0] last_y,     last_y_nxt;
    camera_t        cam_q,      cam_q_nxt;
    logic           frame_done_nxt;

    logic           issue;                      // pixel (x, y) enters the pipeline this cycle
    logic           end_of_row;
    logic           last_pixel;

    always_comb begin
        end_of_row = (x == last_x);
        last_pixel = end_of_row && (y == last_y);
        issue      = (state == ST_RUN) && enable;

        state_nxt      = state;
        x_nxt          = x;
        y_nxt          = y;
        last_x_nxt     = last_x;
        last_y_nxt     = last_y;
        cam_q_nxt      = cam_q;
        frame_done_nxt = 1'b0;

        case (state)
            ST_IDLE: begin
                if (frame_start) begin
                    state_nxt  = ST_RUN;
                    x_nxt      = '0;
                    y_nxt      = '0;
                    last_x_nxt = cfg_width  - 1'b1;
                    last_y_nxt = cfg_height - 1'b1;
                    cam_q_nxt  = cam;           // pipeline is empty in IDLE
                end
            end

            ST_RUN: begin
                if (issue) begin
                    if (last_pixel) begin
                        state_nxt = ST_DRAIN;
                    end else if (end_of_row) begin
                        x_nxt = '0;
                        y_nxt = y + 1'b1;
                    end else begin
                        x_nxt = x + 1'b1;
                    end
                end
            end

            ST_DRAIN: begin
                if (pop && ray.last) begin
                    state_nxt      = ST_IDLE;
                    frame_done_nxt = 1'b1;
                end
            end

            default: begin
                state_nxt = ST_IDLE;
            end
        endcase
    end

    assign busy = (state != ST_IDLE);



    // S1: integer -> FP32, pixel tag

    logic     valid_s1, valid_s1_nxt;
    ray_tag_t tag_s1,   tag_s1_nxt;
    fp32_t    xf_s1,    xf_s1_nxt;
    fp32_t    yf_s1,    yf_s1_nxt;

    always_comb begin
        valid_s1_nxt = valid_s1;
        tag_s1_nxt   = tag_s1;
        xf_s1_nxt    = xf_s1;
        yf_s1_nxt    = yf_s1;

        if (enable) begin
            valid_s1_nxt = issue;
            tag_s1_nxt   = '{pixel: '{y: y, x: x}, last: last_pixel};
            xf_s1_nxt    = uint_to_fp32(16'(x));
            yf_s1_nxt    = uint_to_fp32(16'(y));
        end
    end



    // Tag delay lines

    ray_tag_t tag_y_dly [FMA_LATENCY], tag_y_dly_nxt [FMA_LATENCY];
    fp32_t    xf_y_dly  [FMA_LATENCY], xf_y_dly_nxt  [FMA_LATENCY];
    ray_tag_t tag_x_dly [FMA_LATENCY], tag_x_dly_nxt [FMA_LATENCY];

    always_comb begin
        tag_y_dly_nxt = tag_y_dly;
        xf_y_dly_nxt  = xf_y_dly;
        tag_x_dly_nxt = tag_x_dly;

        if (enable) begin
            tag_y_dly_nxt[0] = tag_s1;
            xf_y_dly_nxt[0]  = xf_s1;
            tag_x_dly_nxt[0] = tag_y_dly[FMA_LATENCY-1];

            for (int i = 1; i < FMA_LATENCY; i++) begin
                tag_y_dly_nxt[i] = tag_y_dly[i-1];
                xf_y_dly_nxt[i]  = xf_y_dly[i-1];
                tag_x_dly_nxt[i] = tag_x_dly[i-1];
            end
        end
    end



    // regs

    // control: reset to a known state
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state      <= ST_IDLE;
            frame_done <= 1'b0;
            valid_s1   <= 1'b0;
        end else begin
            state      <= state_nxt;
            frame_done <= frame_done_nxt;
            valid_s1   <= valid_s1_nxt;
        end
    end

    // data: no reset (set before use, or qualified by a valid)
    always_ff @(posedge clk) begin
        x         <= x_nxt;
        y         <= y_nxt;
        last_x    <= last_x_nxt;
        last_y    <= last_y_nxt;
        cam_q     <= cam_q_nxt;

        tag_s1    <= tag_s1_nxt;
        xf_s1     <= xf_s1_nxt;
        yf_s1     <= yf_s1_nxt;

        tag_y_dly <= tag_y_dly_nxt;
        xf_y_dly  <= xf_y_dly_nxt;
        tag_x_dly <= tag_x_dly_nxt;
    end

    // FMA1: t = y * dy + dir0      FMA2: dir = x * dx + t      (per axis)

    vec3_t t;
    vec3_t dir;
    logic  t_valid_axis   [3];
    logic  dir_valid_axis [3];
    logic  t_valid;                          

    for (genvar a = 0; a < 3; a++) begin : g_axis
        fp_fma #(.LATENCY(FMA_LATENCY)) u_fma_y (
            .clk       (clk),
            .rst_n     (rst_n),
            .enable    (enable),
            .in_valid  (valid_s1),
            .a         (yf_s1),
            .b         (cam_q.dy[a]),
            .c         (cam_q.dir0[a]),
            .out_valid (t_valid_axis[a]),
            .out_data  (t[a])
        );

        fp_fma #(.LATENCY(FMA_LATENCY)) u_fma_x (
            .clk       (clk),
            .rst_n     (rst_n),
            .enable    (enable),
            .in_valid  (t_valid),
            .a         (xf_y_dly[FMA_LATENCY-1]),
            .b         (cam_q.dx[a]),
            .c         (t[a]),
            .out_valid (dir_valid_axis[a]),
            .out_data  (dir[a])
        );
    end

    assign t_valid = t_valid_axis[AXIS_X];


    // output

    assign ray_valid = dir_valid_axis[AXIS_X];
    assign ray       = '{pixel:  tag_x_dly[FMA_LATENCY-1].pixel,
                         last:   tag_x_dly[FMA_LATENCY-1].last,
                         origin: cam_q.origin,
                         dir:    dir,
                         any_hit: 1'b0,
                         color:  '0};

endmodule : ray_gen
