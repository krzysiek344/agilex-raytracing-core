module trav_ctrl
    import rt_pkg::*;
(
    input  logic clk,
    input  logic rst_n,

    output logic init_done,         // 0 for TRAV_SLOTS cycles after reset, no rays yet

    input  box_done_t  box_done,
    input  logic       box_valid,
    output logic       box_ready,

    input  leaf_done_t leaf_done,
    input  logic       leaf_valid,
    output logic       leaf_ready,

    // next job of the ray in out_slot, or the ray is finished
    output slot_t      out_slot,
    output logic       job_valid,
    output trav_job_t  job,
    output logic       ray_done,
    output best_hit_t  ray_best,

    // nearest hit so far, for the next node test, same cycle
    input  slot_t      best_rd_slot,
    output best_hit_t  best_rd,

    output logic       stack_overflow   // stays 1 until reset, the image may have wrong pixels
);

localparam int SLOT_W = $bits(slot_t);
localparam int SP_W   = $clog2(TRAV_STACK_DEPTH);

typedef logic [SP_W:0] sp_t;        // number of entries on the stack

typedef enum logic [1:0] {
    NEXT_CHILD,     // nearest child of the node
    NEXT_POP,       // from the stack
    NEXT_DONE       // ray finished
} next_t;


//------------------------state of every ray----------------------//

typedef struct packed {
    sp_t       sp;
    best_hit_t best;
} ray_state_t;

logic       state_wr_en;
slot_t      state_wr_slot;
ray_state_t state_wr_data;
slot_t      event_slot;
ray_state_t event_state;

// build these memories from MLAB, one copy per read port
(* ramstyle = "MLAB, no_rw_check" *)
ray_state_t state_mem [TRAV_SLOTS];

(* ramstyle = "MLAB, no_rw_check" *)
best_hit_t best_mem [TRAV_SLOTS];

always_ff @(posedge clk) begin
    if (state_wr_en) begin
        state_mem[state_wr_slot] <= state_wr_data;
        best_mem[state_wr_slot]  <= state_wr_data.best;
    end
end

assign event_state = state_mem[event_slot];
assign best_rd     = best_mem[best_rd_slot];


//--------------------init: clear every slot--------------------//

logic [SLOT_W:0] init_cnt, init_cnt_nxt;     // MSB = done

assign init_done = init_cnt[SLOT_W];

always_ff @(posedge clk) begin
    if (!rst_n)
        init_cnt <= '0;
    else
        init_cnt <= init_cnt_nxt;
end

always_comb
    init_cnt_nxt = init_done ? init_cnt : init_cnt + 1'b1;


//--------------------------S1: --------------------------//
// pick one event and read the state of its ray           //
// priority: skipped stack entry, leaf, node              //
// a node with 3 or 4 hits stays here for 2 or 3 cycles   //

logic         valid_s1,      valid_s1_nxt;
slot_t        slot_s1,       slot_s1_nxt;
ray_state_t   state_s1,      state_s1_nxt;
logic         push_s1,       push_s1_nxt;
stack_entry_t push_entry_s1, push_entry_s1_nxt;
logic [1:0]   push_cnt_s1,   push_cnt_s1_nxt;    // children pushed in the previous cycles
logic         last_s1,       last_s1_nxt;        // 0: more children to push
logic         child_s1,      child_s1_nxt;       // next job = nearest child
trav_job_t    child_job_s1,  child_job_s1_nxt;
logic         leaf_s1,       leaf_s1_nxt;
leaf_done_t   leaf_done_s1,  leaf_done_s1_nxt;

logic         retry,         retry_nxt;          // from S3: the popped entry was too far
slot_t        retry_slot,    retry_slot_nxt;
logic [1:0]   push_cnt,      push_cnt_nxt;
logic         box_take;

always_ff @(posedge clk) begin
    if (!rst_n) begin
        valid_s1 <= 1'b0;
        push_cnt <= '0;
    end else begin
        valid_s1 <= valid_s1_nxt;
        push_cnt <= push_cnt_nxt;
    end
end

always_ff @(posedge clk) begin
    slot_s1       <= slot_s1_nxt;
    state_s1      <= state_s1_nxt;
    push_s1       <= push_s1_nxt;
    push_entry_s1 <= push_entry_s1_nxt;
    push_cnt_s1   <= push_cnt_s1_nxt;
    last_s1       <= last_s1_nxt;
    child_s1      <= child_s1_nxt;
    child_job_s1  <= child_job_s1_nxt;
    leaf_s1       <= leaf_s1_nxt;
    leaf_done_s1  <= leaf_done_s1_nxt;
end

always_comb begin
    leaf_ready = init_done && !retry;
    box_take   = init_done && !retry && !leaf_valid && box_valid;

    // farthest child first, so the nearest one is on top
    push_s1_nxt       = box_take && (box_done.count >= 3'd2);
    push_entry_s1_nxt = box_done.children[2'(box_done.count - 3'd1 - 3'(push_cnt))];
    push_cnt_s1_nxt   = push_cnt;
    last_s1_nxt       = !push_s1_nxt || (3'(push_cnt) + 3'd2 == box_done.count);
    box_ready         = box_take && last_s1_nxt;

    push_cnt_nxt = push_cnt;
    if (box_take)
        push_cnt_nxt = last_s1_nxt ? 2'd0 : push_cnt + 1'b1;

    if (retry)
        event_slot = retry_slot;
    else if (leaf_valid)
        event_slot = leaf_done.slot;
    else
        event_slot = box_done.slot;

    valid_s1_nxt     = retry || (leaf_valid && leaf_ready) || box_take;
    slot_s1_nxt      = event_slot;
    state_s1_nxt     = event_state;
    child_s1_nxt     = box_take && (box_done.count != '0);
    child_job_s1_nxt = box_done.children[0].job;
    leaf_s1_nxt      = leaf_valid && leaf_ready;
    leaf_done_s1_nxt = leaf_done;
end


//--------------------------S2: --------------------------//
// nearest hit, push or pop, new state of the ray         //

logic      valid_s2, valid_s2_nxt;
slot_t     slot_s2,  slot_s2_nxt;
next_t     next_s2,  next_s2_nxt;
trav_job_t job_s2,   job_s2_nxt;
best_hit_t best_s2,  best_s2_nxt;

sp_t   push_sp;
logic  stack_full;
logic  stack_wr_en;
logic  leaf_closer;
fp32_t t_limit;
logic  stack_overflow_nxt;

logic [SLOT_W+SP_W-1:0] stack_wr_addr, stack_rd_addr;

always_ff @(posedge clk) begin
    if (!rst_n) begin
        valid_s2       <= 1'b0;
        stack_overflow <= 1'b0;
    end else begin
        valid_s2       <= valid_s2_nxt;
        stack_overflow <= stack_overflow_nxt;
    end
end

always_ff @(posedge clk) begin
    slot_s2 <= slot_s2_nxt;
    next_s2 <= next_s2_nxt;
    job_s2  <= job_s2_nxt;
    best_s2 <= best_s2_nxt;
end

always_comb begin
    // nearest hit, all t > 0, so the bits compare like unsigned integers
    if (state_s1.best.hit)
        t_limit = state_s1.best.t;
    else
        t_limit = leaf_done_s1.any_hit ? ANY_HIT_T_MAX : FP_INF;

    leaf_closer = leaf_s1 && leaf_done_s1.hit && (leaf_done_s1.t < t_limit);

    best_s2_nxt = state_s1.best;
    if (leaf_closer)
        best_s2_nxt = '{hit: 1'b1, t: leaf_done_s1.t, tri_id: leaf_done_s1.tri_id};

    // push
    push_sp            = state_s1.sp + sp_t'(push_cnt_s1);
    stack_full         = (push_sp >= sp_t'(TRAV_STACK_DEPTH));
    stack_wr_en        = valid_s1 && push_s1 && !stack_full;
    stack_wr_addr      = {slot_s1, push_sp[SP_W-1:0]};
    stack_overflow_nxt = stack_overflow || (valid_s1 && push_s1 && stack_full);   // this child is lost

    // what next
    if (child_s1)
        next_s2_nxt = NEXT_CHILD;
    else if ((state_s1.sp == '0) || (leaf_closer && leaf_done_s1.any_hit))
        next_s2_nxt = NEXT_DONE;
    else
        next_s2_nxt = NEXT_POP;

    stack_rd_addr = {slot_s1, SP_W'(state_s1.sp - 1'b1)};
    valid_s2_nxt  = valid_s1 && last_s1;
    slot_s2_nxt   = slot_s1;
    job_s2_nxt    = child_job_s1;

    // new state, a finished ray leaves its slot cleared for the next one
    state_wr_en        = valid_s2_nxt || !init_done;
    state_wr_slot      = init_done ? slot_s1 : init_cnt[SLOT_W-1:0];
    state_wr_data.best = best_s2_nxt;
    state_wr_data.sp   = state_s1.sp;

    if (next_s2_nxt == NEXT_POP)
        state_wr_data.sp = state_s1.sp - 1'b1;
    else if (push_s1)
        state_wr_data.sp = stack_full ? sp_t'(TRAV_STACK_DEPTH) : push_sp + 1'b1;

    if (!init_done || (next_s2_nxt == NEXT_DONE))
        state_wr_data = '0;
end


//------------------------stack----------------------//
// read data in S3, RAM_LATENCY = 2                  //

stack_entry_t top_entry;

ram_prim #(
    .WIDTH ($bits(stack_entry_t)),
    .DEPTH (TRAV_SLOTS * TRAV_STACK_DEPTH)
) u_stack (
    .clk,
    .rd_addr (stack_rd_addr),
    .rd_data (top_entry),
    .wr_en   (stack_wr_en),
    .wr_addr (stack_wr_addr),
    .wr_data (push_entry_s1)
);


//--------------------------S3, output: --------------------------//
// a popped entry farther than the nearest hit goes back to S1    //

logic      valid_s3;
slot_t     slot_s3;
next_t     next_s3;
trav_job_t job_s3;
best_hit_t best_s3;

logic      job_valid_nxt, ray_done_nxt;
trav_job_t job_nxt;

always_ff @(posedge clk) begin
    if (!rst_n) begin
        valid_s3  <= 1'b0;
        retry     <= 1'b0;
        job_valid <= 1'b0;
        ray_done  <= 1'b0;
    end else begin
        valid_s3  <= valid_s2;
        retry     <= retry_nxt;
        job_valid <= job_valid_nxt;
        ray_done  <= ray_done_nxt;
    end
end

always_ff @(posedge clk) begin
    slot_s3    <= slot_s2;
    next_s3    <= next_s2;
    job_s3     <= job_s2;
    best_s3    <= best_s2;
    retry_slot <= retry_slot_nxt;
    out_slot   <= slot_s3;
    job        <= job_nxt;
    ray_best   <= best_s3;
end

always_comb begin
    // both >= 0, so the bits compare like unsigned integers
    retry_nxt = valid_s3 && (next_s3 == NEXT_POP) &&
                best_s3.hit && ({top_entry.t_near, 12'd0} > best_s3.t);
    retry_slot_nxt = slot_s3;

    job_nxt       = (next_s3 == NEXT_POP) ? top_entry.job : job_s3;
    job_valid_nxt = valid_s3 && (next_s3 != NEXT_DONE) && !retry_nxt;
    ray_done_nxt  = valid_s3 && (next_s3 == NEXT_DONE);
end

endmodule
