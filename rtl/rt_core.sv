module rt_core
    import rt_pkg::*;
(
    input logic clk,
    input logic rst_n,

    output logic [35:0] px_data,
    output logic        px_valid,
    input  logic        px_ready,
    output logic        px_eop
);

    logic [X_W-1:0] x, x_next;
    logic [Y_W-1:0] y, y_next;
    logic [7:0]     frame, frame_next;
    logic           handshake, last_x, last_y;
    logic           px_eop_nxt;
    px_t            px;


    assign px_data = px;


    always_ff @(posedge clk) begin
        if (!rst_n) begin
            x        <= '0;
            y        <= '0;
            frame    <= '0;
            px_valid <= 1'b0;
            px_eop   <= '0;
        end else begin
            x        <= x_next;
            y        <= y_next;
            frame    <= frame_next;
            px_valid <= 1'b1;
            px_eop   <= px_eop_nxt;
        end
    end

    always_comb begin
        handshake = px_valid && px_ready;
        last_x    = (x == DISPLAY_WIDTH  - 1);
        last_y    = (y == DISPLAY_HEIGHT - 1);
        px_eop_nxt = 1'b0;

        x_next     = x;
        y_next     = y;
        frame_next = frame;

        if (handshake) begin
            if (last_x) begin
                x_next = '0;
                if (last_y) begin
                    y_next     = '0;
                    frame_next = frame + 1'b1;
                    px_eop_nxt = 1'b1;

                end else begin
                    y_next = y + 1'b1;
                end
            end else begin
                x_next = x + 1'b1;
            end
        end

        px.x   = x;
        px.y   = y;
        px.rgb = pack_rgb565(x[9:2], y[9:2], frame);
    end

endmodule
