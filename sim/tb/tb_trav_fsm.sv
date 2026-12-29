module tb_trav_fsm;
import rt_pkg::*;

localparam int N       = 80*60 + 1000;  // IMG_W * IMG_H + TRAV_RANDOM in gen_vectors.py
localparam int WORDS   = 16;            // origin 3, dir 3, inv_dir 3, org_over_dir 3, dir_neg, hit, t, tri_id
localparam int MAX_ULP = 4;             // fp_rcp is not bit-exact, on a shared edge t may come from the other triangle

logic clk = 0;
logic rst_n = 0;
always #5 clk = ~clk;

ray_prep_t   in_ray;
logic        in_valid = 0;
logic        in_ready;
hit_t        out_hit;
logic        out_valid;
logic        out_ready = 0;
logic [10:0] node_rd_addr;
node_t       node_rd_data;
logic [11:0] tri_rd_addr;
tri_t        tri_rd_data;
logic        node_test, tri_test, stack_overflow;

trav_fsm dut (.*);

scene_mem #(.SCENE_DIR("vectors")) u_scene_mem (
    .clk,
    .node_rd_addr, .node_rd_data,
    .tri_rd_addr,  .tri_rd_data,
    .attr_rd_addr (12'd0), .attr_rd_data (),
    .node_wr_en (1'b0), .node_wr_addr (11'd0), .node_wr_data ('0),
    .tri_wr_en  (1'b0), .tri_wr_addr  (12'd0), .tri_wr_data  ('0),
    .attr_wr_en (1'b0), .attr_wr_addr (12'd0), .attr_wr_data ('0)
);

logic [31:0] vec [N*WORDS];
initial $readmemh("vectors/trav_fsm.hex", vec);

int     errors     = 0;
int     hits       = 0;
int     ties       = 0;     // another triangle at the same distance (shared edge)
int     max_ulp    = 0;
longint cycles     = 0;     // busy with a ray
longint node_tests = 0;
longint tri_tests  = 0;

always @(posedge clk) if (rst_n) begin
    cycles     += longint'(!in_ready);
    node_tests += longint'(node_test);
    tri_tests  += longint'(tri_test);
end

function automatic int ulp(logic [31:0] a, logic [31:0] b);
    if (a[31] != b[31]) return 1000;                 // different sign
    return (a[30:0] > b[30:0]) ? a[30:0] - b[30:0] : b[30:0] - a[30:0];
endfunction

// ---------- check one result against expected ray k ----------
task automatic check(int k);
    int w   = k*WORDS + 13;
    bit bad = 0;
    if (out_hit.pixel !== px_cord_t'(k))    bad = 1;
    if (out_hit.last  !== (k == N-1))       bad = 1;
    if (out_hit.hit   !== vec[w][0])        bad = 1;
    if (out_hit.hit === 1'b1 && vec[w][0]) begin
        hits++;
        if (ulp(out_hit.t, vec[w+1]) > max_ulp) max_ulp = ulp(out_hit.t, vec[w+1]);
        if (ulp(out_hit.t, vec[w+1]) > MAX_ULP) bad = 1;
        else if (32'(out_hit.tri_id) !== vec[w+2]) ties++;
    end
    if (bad) begin
        errors++;
        if (errors < 10)
            $display("ERROR ray %0d: hit %b (%b) t %h (%h) triangle %0d (%0d)", k,
                     out_hit.hit, vec[w][0], out_hit.t, vec[w+1], out_hit.tri_id, vec[w+2]);
    end
endtask

int sent = 0;
int got  = 0;

initial begin
    repeat (3) @(posedge clk);
    @(negedge clk) rst_n = 1;

    while (got < N) begin
        @(negedge clk);
        // in_valid stays 1 until the ray is taken
        if (!in_valid && sent < N && $urandom_range(0, 3) != 0) begin
            in_valid         = 1;
            in_ray           = '0;
            in_ray.ray.pixel = px_cord_t'(sent);
            in_ray.ray.last  = (sent == N-1);
            for (int a = 0; a < 3; a++) begin
                in_ray.ray.origin[a]   = vec[sent*WORDS + a];
                in_ray.ray.dir[a]      = vec[sent*WORDS + 3 + a];
                in_ray.inv_dir[a]      = vec[sent*WORDS + 6 + a];
                in_ray.org_over_dir[a] = vec[sent*WORDS + 9 + a];
            end
            in_ray.dir_neg = vec[sent*WORDS + 12][2:0];
        end
        out_ready = ($urandom_range(0, 3) != 0);

        #1;
        if (out_valid && out_ready) begin
            check(got);
            got++;
        end
        if (in_valid && in_ready) begin
            sent++;
            @(posedge clk);
            #1 in_valid = 0;
        end
    end

    $display("%0d rays, %0d hits, errors = %0d, max t error = %0d ulp, ties = %0d", N, hits, errors, max_ulp, ties);
    $display("per ray: %0.1f cycles, %0.2f node tests, %0.2f triangle tests",
             real'(cycles) / N, real'(node_tests) / N, real'(tri_tests) / N);
    if (stack_overflow) begin
        $display("ERROR: stack overflow");
        errors++;
    end
    if (ties > N/200) begin
        $display("ERROR: too many ties");
        errors++;
    end

    if (errors == 0 && hits > 0) $display("PASS tb_trav_fsm");
    else                         $display("FAIL tb_trav_fsm");
    $finish;
end

initial begin
    #100ms;
    $display("FAIL tb_trav_fsm: timeout, %0d rays done", got);
    $finish;
end

endmodule
