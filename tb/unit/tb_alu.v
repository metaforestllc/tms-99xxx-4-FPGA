`timescale 1ns / 1ps
`default_nettype none
// tb_alu.v - self-checking unit test for alu and jcond.
//
// Three parts:
//   1. Directed cases with hand-computed results (independent of any model).
//   2. Random and edge-value vectors against a reference model written in the
//      style of sim990 3.6.0 simops.c (separate byte arithmetic, carry by
//      comparison, shifts one bit at a time).
//   3. jcond, exhaustively against the sim990 proc2op conditions.
// Prints PASS or FAIL as the last line.

module tb_alu;

`include "alu_ops.vh"

    reg  [4:0]  op;
    reg         bop;
    reg  [15:0] s, d;
    reg  [3:0]  cnt;
    wire [15:0] r;
    wire [5:0]  f, fmask;

    alu dut (.op(op), .bop(bop), .s(s), .d(d), .cnt(cnt), .r(r), .f(f), .fmask(fmask));

    reg  [3:0] cc;
    reg  [5:0] st;
    wire       taken;

    jcond jdut (.cc(cc), .st(st), .taken(taken));

    integer errors = 0;
    integer checks = 0;

    // ------------------------------------------------------------------
    // Reference model.
    // ------------------------------------------------------------------
    reg [15:0] er;
    reg [5:0]  ef, em;      // {L>, A>, EQ, C, OV, OP}

    function [2:0] cmpzero16;
        input [15:0] v;
        begin
            cmpzero16[2] = (v > 0);
            cmpzero16[1] = ($signed(v) > 0);
            cmpzero16[0] = (v == 0);
        end
    endfunction

    function [2:0] cmpzero8;
        input [7:0] v;
        begin
            cmpzero8[2] = (v > 0);
            cmpzero8[1] = ($signed(v) > 0);
            cmpzero8[0] = (v == 0);
        end
    endfunction

    function parity8;
        input [7:0] v;
        integer k, c;
        begin
            c = 0;
            for (k = 0; k < 8; k = k + 1)
                c = c + v[k];
            parity8 = c[0];
        end
    endfunction

    task ref_model;
        reg [7:0]  sb, db, rb;
        reg [15:0] v, prev;
        reg        c, ov, b;
        integer    nn, k;
        begin
            er = 16'h0000; ef = 6'b0; em = 6'b0;
            sb = s[15:8];
            db = d[15:8];
            nn = (cnt == 0) ? 16 : cnt;
            case (op)
                ALU_ADD:
                    if (bop) begin
                        rb = db + sb;
                        ef[2] = (rb < sb);
                        ef[1] = (sb[7] == db[7]) && (db[7] != rb[7]);
                        ef[5:3] = cmpzero8(rb);
                        ef[0] = parity8(rb);
                        er = {rb, 8'h00}; em = 6'b111111;
                    end else begin
                        er = d + s;
                        ef[2] = (er < s);
                        ef[1] = (s[15] == d[15]) && (d[15] != er[15]);
                        ef[5:3] = cmpzero16(er);
                        em = 6'b111110;
                    end
                ALU_SUB:
                    if (bop) begin
                        rb = db - sb;
                        ef[2] = (db >= sb);
                        ef[1] = (sb[7] != db[7]) && (db[7] != rb[7]);
                        ef[5:3] = cmpzero8(rb);
                        ef[0] = parity8(rb);
                        er = {rb, 8'h00}; em = 6'b111111;
                    end else begin
                        er = d - s;
                        ef[2] = (d >= s);
                        ef[1] = (s[15] != d[15]) && (d[15] != er[15]);
                        ef[5:3] = cmpzero16(er);
                        em = 6'b111110;
                    end
                ALU_CMP:
                    if (bop) begin
                        ef[5] = sb > db;
                        ef[4] = $signed(sb) > $signed(db);
                        ef[3] = sb == db;
                        ef[0] = parity8(sb);
                        em = 6'b111001;
                    end else begin
                        ef[5] = s > d;
                        ef[4] = $signed(s) > $signed(d);
                        ef[3] = s == d;
                        em = 6'b111000;
                    end
                ALU_MOV, ALU_SOC, ALU_SZC:
                    if (bop) begin
                        rb = (op == ALU_MOV) ? sb : (op == ALU_SOC) ? (sb | db) : (db & ~sb);
                        ef[5:3] = cmpzero8(rb);
                        ef[0] = parity8(rb);
                        er = {rb, 8'h00}; em = 6'b111001;
                    end else begin
                        er = (op == ALU_MOV) ? s : (op == ALU_SOC) ? (s | d) : (d & ~s);
                        ef[5:3] = cmpzero16(er);
                        em = 6'b111000;
                    end
                ALU_AND, ALU_XOR, ALU_INV: begin
                    er = (op == ALU_AND) ? (d & s) : (op == ALU_XOR) ? (d ^ s) : ~s;
                    ef[5:3] = cmpzero16(er);
                    em = 6'b111000;
                end
                ALU_COC: begin
                    ef[3] = ((s & d) == s);
                    em = 6'b001000;
                end
                ALU_CZC: begin
                    ef[3] = ((s & ~d) == s);
                    em = 6'b001000;
                end
                ALU_NEG: begin
                    er = 16'h0000 - s;
                    ef[2] = (er == 0);
                    ef[1] = (s == 16'h8000);
                    ef[5:3] = cmpzero16(er);
                    em = 6'b111110;
                end
                ALU_ABS: begin
                    ef[5:3] = cmpzero16(s);
                    ef[2] = 1'b0;
                    ef[1] = (s == 16'h8000);
                    er = s[15] ? (16'h0000 - s) : s;
                    em = 6'b111110;
                end
                ALU_SWPB: er = {s[7:0], s[15:8]};
                ALU_CLR:  er = 16'h0000;
                ALU_SETO: er = 16'hFFFF;
                ALU_SRA, ALU_SRL, ALU_SRC: begin
                    v = s; c = 0;
                    for (k = 0; k < nn; k = k + 1) begin
                        c = v[0];
                        if (op == ALU_SRA)      v = {v[15], v[15:1]};
                        else if (op == ALU_SRL) v = {1'b0, v[15:1]};
                        else                    v = {v[0], v[15:1]};
                    end
                    er = v; ef[2] = c;
                    ef[5:3] = cmpzero16(v);
                    em = 6'b111100;
                end
                ALU_SLA: begin
                    v = s; c = 0; ov = 0; b = s[15];
                    for (k = 0; k < nn; k = k + 1) begin
                        c = v[15];
                        prev = v;
                        v = {v[14:0], 1'b0};
                        if (v[15] != b) ov = 1;
                        b = v[15];
                    end
                    er = v; ef[2] = c; ef[1] = ov;
                    ef[5:3] = cmpzero16(v);
                    em = 6'b111110;
                end
                default: ;
            endcase
        end
    endtask

    task check_model;
        begin
            #1;
            ref_model;
            checks = checks + 1;
            if (r !== er || fmask !== em || (f & em) !== (ef & em) || (f & ~fmask) !== 6'b0) begin
                errors = errors + 1;
                if (errors <= 20)
                    $display("MISMATCH op=%0d bop=%0d s=%h d=%h cnt=%0d: r=%h f=%b m=%b, expected r=%h f=%b m=%b",
                             op, bop, s, d, cnt, r, f & fmask, fmask, er, ef & em, em);
            end
        end
    endtask

    // Directed check: expected flags given for the bits in mask xm.
    task directed;
        input [4:0]  t_op;
        input        t_bop;
        input [15:0] t_s, t_d;
        input [3:0]  t_cnt;
        input [15:0] x_r;
        input [5:0]  x_f;
        input [5:0]  x_m;
        begin
            op = t_op; bop = t_bop; s = t_s; d = t_d; cnt = t_cnt;
            #1;
            checks = checks + 1;
            if (r !== x_r || fmask !== x_m || (f & x_m) !== x_f) begin
                errors = errors + 1;
                $display("DIRECTED FAIL op=%0d bop=%0d s=%h d=%h cnt=%0d: r=%h f=%b m=%b, expected r=%h f=%b m=%b",
                         t_op, t_bop, t_s, t_d, t_cnt, r, f & fmask, fmask, x_r, x_f, x_m);
            end
        end
    endtask

    // Random operand with a bias toward edge values.
    function [15:0] pick;
        input integer seed_unused;
        reg [31:0] rr;
        begin
            rr = $random;
            case (rr[3:0])
                4'd0: pick = 16'h0000;
                4'd1: pick = 16'h0001;
                4'd2: pick = 16'h7FFF;
                4'd3: pick = 16'h8000;
                4'd4: pick = 16'hFFFF;
                4'd5: pick = 16'h8080;
                4'd6: pick = {rr[31:24], 8'h00};
                4'd7: pick = 16'h7F00;
                default: pick = $random;
            endcase
        end
    endfunction

    integer i, o;
    reg [5:0] jst;
    reg       jexp;

    initial begin
        // -------- 1. Directed (flags in order L> A> EQ C OV OP) --------
        // A: >7FFF + >0001 = >8000, L> only, overflow, no carry
        directed(ALU_ADD, 0, 16'h0001, 16'h7FFF, 0, 16'h8000, 6'b100010, 6'b111110);
        // A: >FFFF + >0001 = 0, EQ and carry
        directed(ALU_ADD, 0, 16'h0001, 16'hFFFF, 0, 16'h0000, 6'b001100, 6'b111110);
        // A: >8000 + >8000 = 0, EQ, C, OV
        directed(ALU_ADD, 0, 16'h8000, 16'h8000, 0, 16'h0000, 6'b001110, 6'b111110);
        // AB: >7F + >01 = >80, L>, OV, odd parity
        directed(ALU_ADD, 1, 16'h0155, 16'h7FAA, 0, 16'h8000, 6'b100011, 6'b111111);
        // AB: >FF + >01 = >00, EQ, C, even parity
        directed(ALU_ADD, 1, 16'h01FF, 16'hFF00, 0, 16'h0000, 6'b001100, 6'b111111);
        // S: 0 - 1 = >FFFF, borrow so C = 0
        directed(ALU_SUB, 0, 16'h0001, 16'h0000, 0, 16'hFFFF, 6'b100000, 6'b111110);
        // S: 5 - 5 = 0, no borrow so C = 1
        directed(ALU_SUB, 0, 16'h0005, 16'h0005, 0, 16'h0000, 6'b001100, 6'b111110);
        // S: >8000 - 1 = >7FFF, overflow, C = 1
        directed(ALU_SUB, 0, 16'h0001, 16'h8000, 0, 16'h7FFF, 6'b110110, 6'b111110);
        // SB: >03 - >05 = >FE, odd parity (7 ones)
        directed(ALU_SUB, 1, 16'h0500, 16'h0300, 0, 16'hFE00, 6'b100001, 6'b111111);
        // C: source >0001 vs destination >FFFF: logically lower, arithmetically higher
        directed(ALU_CMP, 0, 16'h0001, 16'hFFFF, 0, 16'h0000, 6'b010000, 6'b111000);
        // CB: >80 vs >01: L> only; OP from the source byte (1 one: odd)
        directed(ALU_CMP, 1, 16'h8000, 16'h0100, 0, 16'h0000, 6'b100001, 6'b111001);
        // MOVB >00: EQ, even parity; low byte of the source ignored
        directed(ALU_MOV, 1, 16'h00FF, 16'h1234, 0, 16'h0000, 6'b001000, 6'b111001);
        // SZC: >F0F0 & ~>FF00 = >00F0
        directed(ALU_SZC, 0, 16'hFF00, 16'hF0F0, 0, 16'h00F0, 6'b110000, 6'b111000);
        // COC: all bits of >0101 set in >F1F1
        directed(ALU_COC, 0, 16'h0101, 16'hF1F1, 0, 16'h0000, 6'b001000, 6'b001000);
        // CZC: >0101 vs >F0F0: no common bits
        directed(ALU_CZC, 0, 16'h0101, 16'hF0F0, 0, 16'h0000, 6'b001000, 6'b001000);
        // NEG 0 = 0, carry set
        directed(ALU_NEG, 0, 16'h0000, 16'h0000, 0, 16'h0000, 6'b001100, 6'b111110);
        // NEG >8000 = >8000, overflow
        directed(ALU_NEG, 0, 16'h8000, 16'h0000, 0, 16'h8000, 6'b100010, 6'b111110);
        // NEG 1 = >FFFF
        directed(ALU_NEG, 0, 16'h0001, 16'h0000, 0, 16'hFFFF, 6'b100000, 6'b111110);
        // ABS >FFFE = 2; flags from the original (L> only), C = 0
        directed(ALU_ABS, 0, 16'hFFFE, 16'h0000, 0, 16'h0002, 6'b100000, 6'b111110);
        // ABS >8000 = >8000, OV
        directed(ALU_ABS, 0, 16'h8000, 16'h0000, 0, 16'h8000, 6'b100010, 6'b111110);
        // SWPB, no flags
        directed(ALU_SWPB, 0, 16'h1234, 16'h0000, 0, 16'h3412, 6'b000000, 6'b000000);
        // SRA >8001 by 1 = >C000, carry 1
        directed(ALU_SRA, 0, 16'h8001, 16'h0000, 1, 16'hC000, 6'b100100, 6'b111100);
        // SRA >8000 by 16 (count 0) = >FFFF, carry = bit 15 = 1
        directed(ALU_SRA, 0, 16'h8000, 16'h0000, 0, 16'hFFFF, 6'b100100, 6'b111100);
        // SRL >8000 by 15 = 1, carry 0
        directed(ALU_SRL, 0, 16'h8000, 16'h0000, 15, 16'h0001, 6'b110000, 6'b111100);
        // SRL >8000 by 16 = 0, carry 1
        directed(ALU_SRL, 0, 16'h8000, 16'h0000, 0, 16'h0000, 6'b001100, 6'b111100);
        // SLA >4000 by 1 = >8000, MSB changed: OV, no carry
        directed(ALU_SLA, 0, 16'h4000, 16'h0000, 1, 16'h8000, 6'b100010, 6'b111110);
        // SLA >C000 by 1 = >8000, MSB unchanged, carry 1
        directed(ALU_SLA, 0, 16'hC000, 16'h0000, 1, 16'h8000, 6'b100100, 6'b111110);
        // SLA >FFFF by 16 = 0: last bit out is 1, MSB went 1 -> 0 at the end: OV
        directed(ALU_SLA, 0, 16'hFFFF, 16'h0000, 0, 16'h0000, 6'b001110, 6'b111110);
        // SLA 1 by 16 = 0: carry 1 (bit 0 was the last out), MSB 0,..,0,1,0: OV
        directed(ALU_SLA, 0, 16'h0001, 16'h0000, 0, 16'h0000, 6'b001110, 6'b111110);
        // SRC >0001 by 1 = >8000, carry 1
        directed(ALU_SRC, 0, 16'h0001, 16'h0000, 1, 16'h8000, 6'b100100, 6'b111100);
        // SRC >1234 by 16 = >1234, carry = bit 15 = 0
        directed(ALU_SRC, 0, 16'h1234, 16'h0000, 0, 16'h1234, 6'b110000, 6'b111100);
        // SRC >1234 by 4 = >4123
        directed(ALU_SRC, 0, 16'h1234, 16'h0000, 4, 16'h4123, 6'b110000, 6'b111100);

        // -------- 2. Random against the reference model --------
        for (o = 0; o < 20; o = o + 1) begin
            for (i = 0; i < 20000; i = i + 1) begin
                op  = o[4:0];
                s   = pick(0);
                d   = pick(0);
                cnt = $random;
                bop = (op == ALU_ADD || op == ALU_SUB || op == ALU_CMP ||
                       op == ALU_MOV || op == ALU_SOC || op == ALU_SZC) ? i[0] : 1'b0;
                check_model;
            end
        end
        // Shifts: every count on a spread of values.
        for (o = ALU_SRA; o <= ALU_SRC; o = o + 1)
            for (i = 0; i < 16 * 512; i = i + 1) begin
                op = o[4:0]; bop = 0; d = 0;
                cnt = i[3:0];
                s = (i < 16 * 16) ? (16'h0001 << i[7:4]) : pick(0);
                check_model;
            end

        // -------- 3. jcond, exhaustive --------
        for (i = 0; i < 16 * 64; i = i + 1) begin
            cc = i[3:0];
            jst = i[9:4];
            st = jst;
            #1;
            // {L>, A>, EQ, C, OV, OP} = jst[5:0]
            case (cc)
                4'h0: jexp = 1;
                4'h1: jexp = !jst[4] && !jst[3];
                4'h2: jexp = !jst[5] || jst[3];
                4'h3: jexp = jst[3];
                4'h4: jexp = jst[5] || jst[3];
                4'h5: jexp = jst[4];
                4'h6: jexp = !jst[3];
                4'h7: jexp = !jst[2];
                4'h8: jexp = jst[2];
                4'h9: jexp = !jst[1];
                4'hA: jexp = !jst[5] && !jst[3];
                4'hB: jexp = jst[5] && !jst[3];
                4'hC: jexp = jst[0];
                default: jexp = 0;
            endcase
            checks = checks + 1;
            if (taken !== jexp) begin
                errors = errors + 1;
                if (errors <= 20)
                    $display("JCOND MISMATCH cc=%h st=%b: taken=%b expected %b", cc, jst, taken, jexp);
            end
        end

        $display("tb_alu: %0d checks, %0d errors", checks, errors);
        if (errors == 0) $display("PASS");
        else             $display("FAIL");
        $finish;
    end

endmodule

`default_nettype wire
