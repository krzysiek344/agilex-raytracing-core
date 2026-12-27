
// Test 1: TRI_N rays, one per cycle.
// Test 2: the same rays with random gaps in in_valid.

module tb_tri_intersect;
import rt_pkg::*;

localparam int N       = 4096;   // = TRI_N in gen_vectors.py
localparam int WORDS   = 18;     // words per ray: origin 3, dir 3, m 9, k, hit, t
localparam int MAX_ULP = 2;      // fp_rcp is not bit-exact
localparam int LATENCY = 43;
localparam int TAG_W   = 16;

logic clk = 0;
logic rst_n = 0;
always #5 clk = ~clk;

logic             in_valid = 0;
vec3_t            origin;
vec3_t            dir;
tri_t             tri_data;
logic [TAG_W-1:0] in_tag;
logic             out_valid;
logic             hit;
fp32_t            t;
logic [TAG_W-1:0] out_tag;

tri_intersect #(.TAG_W(TAG_W)) dut (.*);

logic [31:0] vec [N*WORDS];
initial $readmemh("vectors/tri_intersect.hex", vec);

int errors  = 0;
int hits    = 0;
int max_ulp = 0;
int cycle   = 0;
int sent_at [N];

always @(posedge clk) cycle++;

function automatic int ulp(logic [31:0] a, logic [31:0] b);
    if (a[31] != b[31]) return 1000;                 // different sign
    return (a[30:0] > b[30:0]) ? a[30:0] - b[30:0] : b[30:0] - a[30:0];
endfunction

// ---------- check one result against expected ray k ----------
task automatic check(int k);
    int  w   = k*WORDS + 16;
    bit  bad = 0;
    if (out_tag !== TAG_W'(k))              bad = 1;
    if (hit     !== vec[w][0])              bad = 1;
    if (cycle - sent_at[k] != LATENCY)      bad = 1;
    if (hit === 1'b1) begin
        hits++;
        if (ulp(t, vec[w+1]) > max_ulp)     max_ulp = ulp(t, vec[w+1]);
        if (ulp(t, vec[w+1]) > MAX_ULP)     bad = 1;
    end
    if (bad) begin
        errors++;
        if (errors < 10)
            $display("ERROR ray %0d: tag %0d hit %b (%b) t %h (%h) latency %0d",
                     k, out_tag, hit, vec[w][0], t, vec[w+1], cycle - sent_at[k]);
    end
endtask

// ---------- one test: send all N rays, receive and check all N ----------
task automatic run_test(bit gaps);
    int sent = 0;
    int got  = 0;
    while (got < N) begin
        @(negedge clk);
        if (out_valid) begin
            check(got);
            got++;
        end

        in_valid = (sent < N) && (!gaps || $urandom_range(0, 1) == 0);
        if (in_valid) begin
            for (int a = 0; a < 3; a++) begin
                origin[a] = vec[sent*WORDS + a];
                dir[a]    = vec[sent*WORDS + 3 + a];
            end
            for (int i = 0; i < 9; i++)
                tri_data.m[i] = vec[sent*WORDS + 6 + i];
            tri_data.k    = vec[sent*WORDS + 15][1:0];
            in_tag        = TAG_W'(sent);
            sent_at[sent] = cycle;
            sent++;
        end
    end
    in_valid = 0;
endtask

initial begin
    repeat (3) @(posedge clk);
    @(negedge clk) rst_n = 1;

    run_test(0);
    $display("test 1 (one per cycle): errors = %0d, hits = %0d", errors, hits);

    run_test(1);
    $display("test 2 (gaps)         : errors = %0d, max t error = %0d ulp", errors, max_ulp);

    if (errors == 0) $display("PASS tb_tri_intersect");
    else             $display("FAIL tb_tri_intersect");
    $finish;
end

initial begin
    #1ms;
    $display("FAIL tb_tri_intersect: timeout");
    $finish;
end

endmodule
