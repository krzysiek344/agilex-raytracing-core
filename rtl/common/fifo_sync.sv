/*
    Synchronous FIFO
    Latency:     1 cycle
    Throughput : 1 / cycle
*/

module fifo_sync
#(
    parameter int WIDTH = 8,
    parameter int DEPTH = 16  
)(
    input  logic             clk,
    input  logic             rst_n,

    input  logic [WIDTH-1:0] in_data,
    input  logic             in_valid,
    output logic             in_ready,

    output logic [WIDTH-1:0] out_data,
    output logic             out_valid,
    input  logic             out_ready
);

localparam int ADDR_W = $clog2(DEPTH);

logic [ADDR_W:0] wr_ptr, wr_ptr_nxt; // extra MSB tells full from empty
logic [ADDR_W:0] rd_ptr, rd_ptr_nxt;

logic empty, full;
logic in_handshake;  // new word is written
logic out_handshake; // the consumer takes a word

assign in_ready      = !full;
assign out_valid     = !empty;
assign in_handshake  = (in_ready && in_valid);
assign out_handshake = (out_ready && out_valid);


//------------full / empty---------------//

assign empty = (wr_ptr == rd_ptr);
assign full  = (wr_ptr[ADDR_W-1:0] == rd_ptr[ADDR_W-1:0]) &&
               (wr_ptr[ADDR_W]     != rd_ptr[ADDR_W]);


//------------pointers---------------//

always_ff @(posedge clk) begin
    if (!rst_n) begin
        wr_ptr <= '0;
        rd_ptr <= '0;
    end else begin
        wr_ptr <= wr_ptr_nxt;
        rd_ptr <= rd_ptr_nxt;
    end
end

always_comb begin
    wr_ptr_nxt = wr_ptr;
    rd_ptr_nxt = rd_ptr;

    if (in_handshake)
        wr_ptr_nxt = wr_ptr + 1'b1;

    if (out_handshake)
        rd_ptr_nxt = rd_ptr + 1'b1;
end


//------------memory---------------//

// build this memory from MLAB
(* ramstyle = "MLAB, no_rw_check" *)
logic [WIDTH-1:0] mem [DEPTH];

always_ff @(posedge clk) begin
    if (in_handshake)
        mem[wr_ptr[ADDR_W-1:0]] <= in_data;
end

assign out_data = mem[rd_ptr[ADDR_W-1:0]];

endmodule 