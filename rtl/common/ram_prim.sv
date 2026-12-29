/*
    M20K memory
*/

module ram_prim
#(
    parameter int WIDTH     = 40,
    parameter int DEPTH     = 512,
    parameter     INIT_FILE = "",   // $readmemh:  "" = not initialized
    localparam int ADDR_W   = $clog2(DEPTH)
)(
    input  logic              clk,

    input  logic [ADDR_W-1:0] rd_addr,
    output logic [WIDTH-1:0]  rd_data,

    input  logic              wr_en,
    input  logic [ADDR_W-1:0] wr_addr,
    input  logic [WIDTH-1:0]  wr_data
);

// M20K
(* ramstyle = "M20K, no_rw_check" *)
logic [WIDTH-1:0] mem [DEPTH];

logic [WIDTH-1:0] rd_data_s1;

initial begin
    if (INIT_FILE != "")
        $readmemh(INIT_FILE, mem);
end

always_ff @(posedge clk) begin
    if (wr_en)
        mem[wr_addr] <= wr_data;

    rd_data_s1 <= mem[rd_addr];
    rd_data    <= rd_data_s1;
end

endmodule
