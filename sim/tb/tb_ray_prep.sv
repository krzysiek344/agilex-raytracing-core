
// Test 1: RAY_PREP_N rays, out_ready = 1 all the time, one ray per cycle in and out.
// Test 2: the same rays, out_ready mostly 0, so the credits run out and in_ready drops.

module tb_ray_prep;
import rt_pkg::*;

localparam int N       = 64;     // = RAY_PREP_N in gen_vectors.py
localparam int MAX_ULP = 2;

logic clk = 0;
logic rst_n = 0;
always #5 clk = ~clk;

ray_t      in_ray;
logic      in_valid = 0;
logic      in_ready;
ray_prep_t out_ray;
logic      out_valid;
logic      out_ready = 0;

ray_prep dut (.*);

logic [31:0] vec [N*16];         // 16 words per ray, see gen_vectors.py
initial $readmemh("vectors/ray_prep.hex", vec);

int errors = 0;
int stalls = 0;

function automatic int ulp(logic [31:0] a, logic [31:0] b);
    if (a[31] != b[31]) return 1000;                 // different sign
    return (a[30:0] > b[30:0]) ? a[30:0] - b[30:0] : b[30:0] - a[30:0];
endfunction

// ---------- check one output ray against expected ray k ----------
task automatic check(int k);
    int w = k*16 + 6;                                // expected words of ray k
    for (int a = 0; a < 3; a++) begin
        if (out_ray.ray.dir[a]      !== vec[w+a])               errors++;
        if (ulp(out_ray.inv_dir[a],      vec[w+3+a]) > MAX_ULP) errors++;
        if (ulp(out_ray.org_over_dir[a], vec[w+6+a]) > MAX_ULP) errors++;
        if (out_ray.ray.origin[a]   !== vec[k*16+a])            errors++;
    end
    if (out_ray.dir_neg      !== vec[w+9][2:0])                 errors++;
    if (out_ray.ray.pixel    !== px_cord_t'(k))                 errors++;
    if (errors != 0 && errors < 10)
        $display("ERROR ray %0d: got inv %h %h %h ood %h %h %h", k,
                 out_ray.inv_dir[0], out_ray.inv_dir[1], out_ray.inv_dir[2],
                 out_ray.org_over_dir[0], out_ray.org_over_dir[1], out_ray.org_over_dir[2]);
endtask

// ---------- one test: send all N rays, receive and check all N ----------
task automatic run_test(bit stall);
    int sent = 0;
    int got  = 0;
    while (got < N) begin
        @(negedge clk);
        // input: next ray from the file
        in_valid = (sent < N);
        if (sent < N) begin
            in_ray        = '0;
            in_ray.pixel  = px_cord_t'(sent);
            in_ray.last   = (sent == N-1);
            for (int a = 0; a < 3; a++) begin
                in_ray.origin[a] = vec[sent*16 + a];
                in_ray.dir[a]    = vec[sent*16 + 3 + a];
            end
        end
        // output: always ready, or ready only 1 cycle in 8
        out_ready = stall ? ($urandom_range(0, 7) == 0) : 1'b1;

        @(posedge clk);
        if (in_valid && in_ready)   sent++;
        if (!in_ready)              stalls++;
        if (out_valid && out_ready) begin
            check(got);
            got++;
        end
    end
    @(negedge clk);
    in_valid  = 0;
    out_ready = 0;
endtask

initial begin
    repeat (3) @(posedge clk);
    rst_n = 1;

    run_test(0);
    $display("test 1 (no stall): errors = %0d", errors);

    run_test(1);
    $display("test 2 (stall)   : errors = %0d, cycles with in_ready = 0: %0d", errors, stalls);
    if (stalls == 0) begin
        $display("ERROR: credits never ran out");
        errors++;
    end

    if (errors == 0) $display("PASS tb_ray_prep");
    else             $display("FAIL tb_ray_prep");
    $finish;
end

initial begin
    #1ms;
    $display("FAIL tb_ray_prep: timeout");
    $finish;
end

endmodule
