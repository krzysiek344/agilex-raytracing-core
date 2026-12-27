// Test 1: BOX4_N nodes, one per cycle.
// Test 2: the same nodes with random gaps in in_valid.
// Results are bit-exact: only FMA inside, 1/dir comes from the vectors.

module tb_box4_intersect;
import rt_pkg::*;

localparam int N       = 4096;   // = BOX4_N in gen_vectors.py
localparam int WORDS   = 29;     // inv_dir 3, org_over_dir 3, dir_neg, t_closest, node 13, 4 x {info, t_near}
localparam int LATENCY = 17;
localparam int TAG_W   = 16;

logic clk = 0;
logic rst_n = 0;
always #5 clk = ~clk;

logic             in_valid = 0;
vec3_t            inv_dir;
vec3_t            org_over_dir;
logic [2:0]       dir_neg;
fp32_t            t_closest;
node_t            node;
logic [TAG_W-1:0] in_tag;
logic             out_valid;
child_hit_t [3:0] children;
logic [TAG_W-1:0] out_tag;

box4_intersect #(.TAG_W(TAG_W)) dut (.*);

logic [31:0] vec [N*WORDS];
initial $readmemh("vectors/box4_intersect.hex", vec);

int errors = 0;
int cycle  = 0;
int sent_at [N];
int hit_count [5] = '{default: 0};   // nodes with 0..4 children hit

always @(posedge clk) cycle++;

// ---------- check one result against expected node k ----------
task automatic check(int k);
    int          w    = k*WORDS + 21;
    int          hits = 0;
    bit          bad  = 0;
    logic [20:0] info;      // {hit, leaf, tri_count, addr}

    if (out_tag !== TAG_W'(k))         bad = 1;
    if (cycle - sent_at[k] != LATENCY) bad = 1;

    for (int i = 0; i < 4; i++) begin
        info = {children[i].hit, children[i].leaf, children[i].tri_count, children[i].addr};
        if (children[i].hit !== vec[w + 2*i][20]) bad = 1;
        if (vec[w + 2*i][20]) begin
            hits++;
            if (info               !== vec[w + 2*i][20:0]) bad = 1;
            if (children[i].t_near !== vec[w + 2*i + 1])   bad = 1;
        end
    end
    hit_count[hits]++;

    if (bad) begin
        errors++;
        if (errors < 10) begin
            $display("ERROR node %0d: tag %0d latency %0d", k, out_tag, cycle - sent_at[k]);
            for (int i = 0; i < 4; i++)
                $display("    child %0d: hit %b leaf %b count %0d addr %h t %h, expected info %h t %h", i,
                         children[i].hit, children[i].leaf, children[i].tri_count, children[i].addr,
                         children[i].t_near, vec[w + 2*i], vec[w + 2*i + 1]);
        end
    end
endtask

// ---------- one test: send all N nodes, receive and check all N ----------
task automatic run_test(bit gaps);
    int           sent = 0;
    int           got  = 0;
    int           w;
    logic [415:0] node_words;

    while (got < N) begin
        @(negedge clk);
        if (out_valid) begin
            check(got);
            got++;
        end

        in_valid = (sent < N) && (!gaps || $urandom_range(0, 1) == 0);
        if (in_valid) begin
            w = sent*WORDS;
            for (int a = 0; a < 3; a++) begin
                inv_dir[a]      = vec[w + a];
                org_over_dir[a] = vec[w + 3 + a];
            end
            dir_neg   = vec[w + 6][2:0];
            t_closest = vec[w + 7];
            for (int i = 0; i < 13; i++)
                node_words[32*i +: 32] = vec[w + 8 + i];
            node          = node_words[399:0];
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
    $display("test 1 (one per cycle): errors = %0d, nodes with 0/1/2/3/4 hits: %0d %0d %0d %0d %0d", errors,
             hit_count[0], hit_count[1], hit_count[2], hit_count[3], hit_count[4]);

    run_test(1);
    $display("test 2 (gaps)         : errors = %0d", errors);

    if (errors == 0) $display("PASS tb_box4_intersect");
    else             $display("FAIL tb_box4_intersect");
    $finish;
end

initial begin
    #1ms;
    $display("FAIL tb_box4_intersect: timeout");
    $finish;
end

endmodule
