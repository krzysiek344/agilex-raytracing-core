// Test 1: the Cornell scene from the .hex files, one read per cycle.
// Test 2: every address of every memory gets a new random word.
// Test 3: writes to one memory at a time while all are read, the other addresses do not change.
// Every read is checked exactly LATENCY cycles after its address.

module tb_scene_mem;
import rt_pkg::*;

localparam int NODE_DEPTH = 2048;
localparam int TRI_DEPTH  = 4096;
localparam int LATENCY    = 2;
localparam int N_RANDOM   = 20000;

logic clk = 0;
always #5 clk = ~clk;

logic [10:0] node_rd_addr = 0, node_wr_addr = 0;
logic [11:0] tri_rd_addr  = 0, tri_wr_addr  = 0;
logic [11:0] attr_rd_addr = 0, attr_wr_addr = 0;
node_t       node_rd_data, node_wr_data;
tri_t        tri_rd_data,  tri_wr_data;
tri_attr_t   attr_rd_data, attr_wr_data;
logic        node_wr_en = 0, tri_wr_en = 0, attr_wr_en = 0;

scene_mem #(
    .NODE_DEPTH (NODE_DEPTH),
    .TRI_DEPTH  (TRI_DEPTH),
    .SCENE_DIR  ("vectors")
) dut (.*);

// expected contents
logic [399:0] nodes [NODE_DEPTH];
logic [289:0] tris  [TRI_DEPTH];
logic [39:0]  attrs [TRI_DEPTH];
logic [31:0]  count [2];                // nodes, triangles

typedef struct {
    bit           check;
    logic [399:0] node;
    logic [289:0] tri_word;
    logic [39:0]  attr;
} expected_t;

expected_t expected [LATENCY+1];        // [0] = addresses set now
int errors  = 0;
int checked = 0;

// ---------- one cycle: check the oldest read, then start a new one ----------
task automatic cycle(int node_a, int tri_a, int attr_a, bit check);
    node_rd_addr = 11'(node_a);
    tri_rd_addr  = 12'(tri_a);
    attr_rd_addr = 12'(attr_a);
    expected[0]  = '{check, nodes[node_a], tris[tri_a], attrs[attr_a]};

    // the memory model takes the write at the same clock edge as the DUT
    if (node_wr_en) nodes[node_wr_addr] = node_wr_data;
    if (tri_wr_en)  tris[tri_wr_addr]   = tri_wr_data;
    if (attr_wr_en) attrs[attr_wr_addr] = attr_wr_data;

    @(negedge clk);
    for (int i = LATENCY; i > 0; i--)
        expected[i] = expected[i-1];

    if (expected[LATENCY].check) begin
        checked++;
        if (node_rd_data !== expected[LATENCY].node ||
            tri_rd_data  !== expected[LATENCY].tri_word  ||
            attr_rd_data !== expected[LATENCY].attr) begin
            errors++;
            if (errors < 10)
                $display("ERROR read %0d\n    node %h expected %h\n    tri  %h expected %h\n    attr %h expected %h",
                         checked, node_rd_data, expected[LATENCY].node, tri_rd_data, expected[LATENCY].tri_word,
                         attr_rd_data, expected[LATENCY].attr);
        end
    end
endtask

task automatic flush();
    {node_wr_en, tri_wr_en, attr_wr_en} = '0;
    repeat (LATENCY) cycle(0, 0, 0, 0);
endtask

task automatic random_write_data();
    logic [415:0] r;
    for (int i = 0; i < 13; i++) r[32*i +: 32] = $urandom;
    node_wr_data = r[399:0];
    for (int i = 0; i < 13; i++) r[32*i +: 32] = $urandom;
    tri_wr_data  = r[289:0];
    attr_wr_data = r[339:300];
endtask

int node_a, tri_a, attr_a;

initial begin
    $readmemh("vectors/scene_mem_count.hex", count);
    $readmemh("vectors/nodes.hex", nodes);
    $readmemh("vectors/tris.hex",  tris);
    $readmemh("vectors/attrs.hex", attrs);
    @(negedge clk);

    // attributes are read in the opposite order, so a swapped address is visible
    for (int i = 0; i < count[1]; i++)
        cycle(i % count[0], i, count[1] - 1 - i, 1);
    flush();
    $display("test 1 (scene from .hex): %0d nodes, %0d triangles, errors = %0d", count[0], count[1], errors);

    for (int i = 0; i < TRI_DEPTH; i++) begin
        random_write_data();
        {node_wr_en, tri_wr_en, attr_wr_en} = {i < NODE_DEPTH, 1'b1, 1'b1};
        node_wr_addr = 11'(i);
        tri_wr_addr  = 12'(i);
        attr_wr_addr = 12'(TRI_DEPTH - 1 - i);
        cycle(0, 0, 0, 0);
    end
    flush();
    for (int i = 0; i < TRI_DEPTH; i++)
        cycle(i % NODE_DEPTH, i, TRI_DEPTH - 1 - i, 1);
    flush();
    $display("test 2 (new contents)   : errors = %0d", errors);

    for (int i = 0; i < N_RANDOM; i++) begin
        random_write_data();
        {node_wr_en, tri_wr_en, attr_wr_en} = 3'b001 << $urandom_range(0, 3);   // 3: no write
        node_wr_addr = 11'($urandom);
        tri_wr_addr  = 12'($urandom);
        attr_wr_addr = 12'($urandom);
        node_a = $urandom_range(0, NODE_DEPTH - 1);
        tri_a  = $urandom_range(0, TRI_DEPTH - 1);
        attr_a = $urandom_range(0, TRI_DEPTH - 1);
        // read and write of the same address in one cycle is undefined, do not check it
        cycle(node_a, tri_a, attr_a, !(node_wr_en && node_wr_addr == 11'(node_a)) &&
                                     !(tri_wr_en  && tri_wr_addr  == 12'(tri_a))  &&
                                     !(attr_wr_en && attr_wr_addr == 12'(attr_a)));
    end
    flush();
    for (int i = 0; i < TRI_DEPTH; i++)
        cycle(i % NODE_DEPTH, i, i, 1);
    flush();
    $display("test 3 (random writes)  : errors = %0d, %0d reads checked", errors, checked);

    if (errors == 0 && checked > N_RANDOM) $display("PASS tb_scene_mem");
    else                                   $display("FAIL tb_scene_mem");
    $finish;
end

initial begin
    #10ms;
    $display("FAIL tb_scene_mem: timeout");
    $finish;
end

endmodule
