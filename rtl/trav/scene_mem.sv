/*
    Scene memory: BVH nodes, triangles and triangle attributes, three independent memories
*/

module scene_mem
    import rt_pkg::*;
#(
    parameter int NODE_DEPTH = 2048,
    parameter int TRI_DEPTH  = 4096,
    parameter     SCENE_DIR  = "rtl/rt_core/scenes/cornell",  // local folder, not included in repo
    localparam int NODE_ADDR_W = $clog2(NODE_DEPTH),
    localparam int TRI_ADDR_W  = $clog2(TRI_DEPTH)
)(
    input  logic                   clk,

    // read
    input  logic [NODE_ADDR_W-1:0] node_rd_addr,
    output node_t                  node_rd_data,

    input  logic [TRI_ADDR_W-1:0]  tri_rd_addr,
    output tri_t                   tri_rd_data,

    input  logic [TRI_ADDR_W-1:0]  attr_rd_addr,
    output tri_attr_t              attr_rd_data,

    // write
    input  logic                   node_wr_en,
    input  logic [NODE_ADDR_W-1:0] node_wr_addr,
    input  node_t                  node_wr_data,

    input  logic                   tri_wr_en,
    input  logic [TRI_ADDR_W-1:0]  tri_wr_addr,
    input  tri_t                   tri_wr_data,

    input  logic                   attr_wr_en,
    input  logic [TRI_ADDR_W-1:0]  attr_wr_addr,
    input  tri_attr_t              attr_wr_data
);

ram_prim #(
    .WIDTH     ($bits(node_t)),
    .DEPTH     (NODE_DEPTH),
    .INIT_FILE ({SCENE_DIR, "/nodes.hex"})
) u_nodes (
    .clk,
    .rd_addr (node_rd_addr),
    .rd_data (node_rd_data),
    .wr_en   (node_wr_en),
    .wr_addr (node_wr_addr),
    .wr_data (node_wr_data)
);

ram_prim #(
    .WIDTH     ($bits(tri_t)),
    .DEPTH     (TRI_DEPTH),
    .INIT_FILE ({SCENE_DIR, "/tris.hex"})
) u_tris (
    .clk,
    .rd_addr (tri_rd_addr),
    .rd_data (tri_rd_data),
    .wr_en   (tri_wr_en),
    .wr_addr (tri_wr_addr),
    .wr_data (tri_wr_data)
);

ram_prim #(
    .WIDTH     ($bits(tri_attr_t)),
    .DEPTH     (TRI_DEPTH),
    .INIT_FILE ({SCENE_DIR, "/attrs.hex"})
) u_attrs (
    .clk,
    .rd_addr (attr_rd_addr),
    .rd_data (attr_rd_data),
    .wr_en   (attr_wr_en),
    .wr_addr (attr_wr_addr),
    .wr_data (attr_wr_data)
);

endmodule
