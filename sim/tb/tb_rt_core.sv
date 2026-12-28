// The whole core: one 80x60 frame of the Cornell box, compared with the Python model, then the start of the next one.


module tb_rt_core;
import rt_pkg::*;

localparam int W         = 80;      // = IMG_W, IMG_H in gen_vectors.py
localparam int H         = 60;
localparam int N         = W*H;
localparam int N_NEXT    = 2*W;     // pixels checked in the second frame
localparam int MAX_DIFF  = N/200;   // fp_rcp is not bit-exact, a pixel on an edge may hit the other side

// the default view for 80x60, compared with rt_core_cam.hex below
localparam camera_t CAM = '{
    origin: {32'h4059999A, 32'h3F800000, 32'h00000000},
    dir0:   {32'hBF800000, 32'h3EB73F34, 32'hBEF55D4E},
    dx:     {32'h00000000, 32'h80000000, 32'h3C46C6BA},
    dy:     {32'h80000000, 32'hBC46C6BA, 32'h80000000}
};

logic clk = 0;
logic rst_n = 0;
always #5 clk = ~clk;

logic [35:0] px_data;
logic        px_valid;
logic        px_ready = 0;
logic        px_eop;
px_t         px;

rt_core #(
    .WIDTH     (W),
    .HEIGHT    (H),
    .CAM       (CAM),
    .SCENE_DIR ("vectors")
) dut (.*);

assign px = px_data;

logic [31:0] cam_words [12];
logic [31:0] expected  [N];
rgb565_t     image     [N];

int errors = 0;
int diff   = 0;                     // pixels with another color than in the model
int got    = 0;
int file;

task automatic check();
    int k = got % N;                // rows from the top, one ray at a time keeps the order
    if (px.pixel_cords.x !== X_W'(k % W) || px.pixel_cords.y !== Y_W'(k / W) || px_eop !== (k == N-1)) begin
        errors++;
        if (errors < 10)
            $display("ERROR pixel %0d: x %0d y %0d eop %b", got, px.pixel_cords.x, px.pixel_cords.y, px_eop);
    end
    if (px.rgb !== expected[k][15:0]) begin
        diff++;
        if (diff < 10)
            $display("pixel (%0d, %0d): color %h, model %h", k % W, k / W, px.rgb, expected[k][15:0]);
    end
    if (got < N) image[k] = px.rgb;
endtask

initial begin
    $readmemh("vectors/rt_core_cam.hex", cam_words);
    $readmemh("vectors/rt_core_px.hex", expected);
    for (int a = 0; a < 3; a++)
        if (CAM.origin[a] !== cam_words[a]     || CAM.dir0[a] !== cam_words[3 + a] ||
            CAM.dx[a]     !== cam_words[6 + a] || CAM.dy[a]   !== cam_words[9 + a]) begin
            $display("ERROR: CAM, axis %0d, is not the camera from rt_core_cam.hex", a);
            errors++;
        end

    repeat (3) @(posedge clk);
    @(negedge clk) rst_n = 1;

    while (got < N + N_NEXT) begin
        @(negedge clk);
        px_ready = ($urandom_range(0, 3) != 0);
        #1;
        if (px_valid && px_ready) begin
            check();
            got++;
            if (got == N) begin
                @(negedge clk);
                px_ready = 0;
                $display("frame: %0d cycles, %0d node tests, %0d triangle tests, %0d cycles of px_ready = 0",
                         dut.DEBUG_last_frame.cycles, dut.DEBUG_last_frame.node_tests,
                         dut.DEBUG_last_frame.tri_tests, dut.DEBUG_last_frame.px_stalls);
            end
        end
    end

    file = $fopen("rt_core.ppm", "w");
    $fwrite(file, "P3\n%0d %0d\n255\n", W, H);
    for (int i = 0; i < N; i++)
        $fwrite(file, "%0d %0d %0d\n", {image[i].red, 3'd0}, {image[i].green, 2'd0}, {image[i].blue, 3'd0});
    $fclose(file);

    if (dut.DEBUG_stack_overflow) begin
        $display("ERROR: stack overflow");
        errors++;
    end
    $display("%0d pixels, errors = %0d, other color than in the model: %0d (limit %0d)", got, errors, diff, MAX_DIFF);
    if (errors == 0 && diff <= MAX_DIFF) $display("PASS tb_rt_core");
    else                                 $display("FAIL tb_rt_core");
    $finish;
end

initial begin
    #200ms;
    $display("FAIL tb_rt_core: timeout, %0d pixels", got);
    $finish;
end

endmodule
