`timescale 1ns / 1ps
`default_nettype none
// tb_mapper.v - self-checking unit test for mapper.
//
// Directed: reset state, the TPCS window, the Asm Ref example (>1100 with
// B2 = >188F -> >0322E0), limit masking, staging isolation, mapping errors.
// Random: map file loads, map enable changes and translations against a
// reference written from sim990 3.6.0 mapaddr().
// TIM99610 mode (decision 81): register writes and readback, random
// translations in both PSEL states, the 990 files left alone.
// Prints PASS or FAIL as the last line.

module tb_mapper;

    reg         clk = 0;
    reg         rst = 1;
    reg  [15:0] la = 0;
    reg  [1:0]  mf = 0;
    reg  [4:0]  ph = 0;
    wire [20:0] pa;
    wire        err, tpcs;
    reg         men_we = 0, men_d = 0;
    wire        map_en;
    reg         ld_we = 0;
    reg  [2:0]  ld_idx = 0;
    reg  [15:0] ld_data = 0;
    reg         ld_commit = 0;
    reg  [1:0]  ld_file = 0;
    reg  [1:0]  rd_file = 0;
    reg  [2:0]  rd_idx = 0;
    wire [15:0] rd_data;
    reg         p610 = 0, dw_we = 0;
    reg  [3:0]  xm = 0;                 // decisions 83, 85: {MSV, LDI, IDS, PROT}
    reg         vec = 0;                // a vector fetch
    reg         acc = 0, we = 0, ifetch = 0, ldx = 0, rd_hi = 0;
    reg  [11:0] pg [0:15];              // reference TIM99610 registers
    integer     n6, w6;
    reg  [15:0] a6;

    mapper dut (.clk(clk), .rst(rst), .la(la), .mf(mf), .ph(ph), .pa(pa), .err(err), .tpcs(tpcs), .p610(p610),
                .xm(xm), .vec(vec), .acc(acc), .we(we), .ifetch(ifetch), .ldx(ldx),
                .men_we(men_we), .men_d(men_d), .map_en(map_en), .nomap(1'b0), .nowin(1'b0),
                .ld_we(ld_we), .ld_idx(ld_idx), .ld_data(ld_data),
                .ld_commit(ld_commit), .ld_file(ld_file), .dw_we(dw_we),
                .rd_file(rd_file), .rd_idx(rd_idx), .rd_hi(rd_hi), .rd_data(rd_data));

    always #5 clk = ~clk;

    // decision 83 helpers
    task w610(input [1:0] f, input [2:0] i, input [15:0] d);
        begin
            @(negedge clk); dw_we = 1; ld_file = f; ld_idx = i; ld_data = d;
            @(negedge clk); dw_we = 0;
        end
    endtask
    task expect_x(input [15:0] a, input w, input fi, input lx, input [20:0] xp, input xe);
        begin
            la = a; mf = 1; we = w; ifetch = fi; ldx = lx;
            #1;
            checks = checks + 1;
            if (pa !== xp || err !== xe) begin
                errors = errors + 1;
                $display("X FAIL la=%h we=%b if=%b ldx=%b xm=%b: pa=%h err=%b, expected %h %b",
                         a, w, fi, lx, xm, pa, err, xp, xe);
            end
            we = 0; ifetch = 0; ldx = 0;
        end
    endtask
    task expect_rd(input [1:0] f, input [2:0] i, input h, input [15:0] x);
        begin
            rd_file = f; rd_idx = i; rd_hi = h;
            #1;
            checks = checks + 1;
            if (rd_data !== x) begin
                errors = errors + 1;
                $display("X READ FAIL f=%0d i=%0d hi=%b: %h, expected %h", f, i, h, rd_data, x);
            end
            rd_hi = 0;
        end
    endtask
    task w610s(input i3, input [2:0] i, input [15:0] d);   // the supervisor set (decision 85)
        begin
            @(negedge clk); dw_we = 1; rd_hi = 1; ld_file = {1'b1, i3}; ld_idx = i; ld_data = d;
            @(negedge clk); dw_we = 0; rd_hi = 0;
        end
    endtask
    task expect_s(input [15:0] a, input w, input fi, input v, input [20:0] xp, input xe);
        begin
            la = a; mf = 0; we = w; ifetch = fi; vec = v;
            #1;
            checks = checks + 1;
            if (pa !== xp || err !== xe) begin
                errors = errors + 1;
                $display("S FAIL la=%h we=%b if=%b vec=%b xm=%b: pa=%h err=%b, expected %h %b",
                         a, w, fi, v, xm, pa, err, xp, xe);
            end
            we = 0; ifetch = 0; vec = 0; mf = 1;
        end
    endtask
    task fault(input [15:0] a, input w, input fi, input lx);
        begin
            @(negedge clk); la = a; mf = 1; we = w; ifetch = fi; ldx = lx; acc = 1;
            @(negedge clk); acc = 0; we = 0; ifetch = 0; ldx = 0;
        end
    endtask

    integer errors = 0;
    integer checks = 0;

    // Reference state: map files as sim990 stores them (limits & >FFE0).
    reg [15:0] rl [0:8];
    reg [15:0] rb [0:8];
    reg        ren;

    // Reference translation (sim990 mapaddr, 990/10A, no breakpoints).
    reg [20:0] xpa;
    reg        xerr, xtpcs;
    task ref_xlate;
        input [15:0] a;
        input [1:0]  file;
        reg   [15:0] l, b;
        integer      k;
        begin
            xerr = 0; xtpcs = 0; xpa = 0;
            if (file == 3) begin                // physical (990/12 SLSP)
                xpa = {ph, a};
            end else if (!ren) begin
                xpa = a;
                if (a >= 16'hF800) begin xpa = a + 21'h1F0000; xtpcs = 1; end
            end else if (file == 0 && a >= 16'hF800) begin
                xpa = a + 21'h1F0000; xtpcs = 1;
            end else begin
                k = file * 3;
                if ((a & 16'hFFE0) <= (~rl[k] & 16'hFFE0))          b = rb[k];
                else if ((a & 16'hFFE0) <= (~rl[k + 1] & 16'hFFE0)) b = rb[k + 1];
                else if ((a & 16'hFFE0) <= (~rl[k + 2] & 16'hFFE0)) b = rb[k + 2];
                else xerr = 1;
                if (!xerr) xpa = (({5'b0, b} << 5) + a) & 21'h1FFFFF;
            end
        end
    endtask

    task check_xlate;
        input [15:0] a;
        input [1:0]  file;
        begin
            la = a; mf = file;
            #1;
            ref_xlate(a, file);
            checks = checks + 1;
            if (err !== xerr || tpcs !== xtpcs || (!xerr && pa !== xpa)) begin
                errors = errors + 1;
                if (errors <= 20)
                    $display("MISMATCH la=%h mf=%0d map_en=%b: pa=%h err=%b tpcs=%b, expected pa=%h err=%b tpcs=%b",
                             a, file, map_en, pa, err, tpcs, xpa, xerr, xtpcs);
            end
        end
    endtask

    task expect_pa;
        input [15:0] a;
        input [1:0]  file;
        input [20:0] want;
        input        want_err;
        begin
            la = a; mf = file;
            #1;
            checks = checks + 1;
            if (err !== want_err || (!want_err && pa !== want)) begin
                errors = errors + 1;
                $display("DIRECTED FAIL la=%h mf=%0d: pa=%h err=%b, expected pa=%h err=%b",
                         a, file, pa, err, want, want_err);
            end
        end
    endtask

    // Load six words into a map file through the staging buffer.
    task load_file;
        input [1:0]  file;
        input [15:0] l1, b1, l2, b2, l3, b3;
        reg   [15:0] w [0:5];
        integer      k;
        begin
            w[0] = l1; w[1] = b1; w[2] = l2; w[3] = b2; w[4] = l3; w[5] = b3;
            for (k = 0; k < 6; k = k + 1) begin
                @(negedge clk);
                ld_we = 1; ld_idx = k; ld_data = w[k];
            end
            @(negedge clk);
            ld_we = 0;
            ld_commit = 1; ld_file = file;
            @(negedge clk);
            ld_commit = 0;
            if (file != 3) begin
                rl[file * 3]     = l1 & 16'hFFE0; rb[file * 3]     = b1;
                rl[file * 3 + 1] = l2 & 16'hFFE0; rb[file * 3 + 1] = b2;
                rl[file * 3 + 2] = l3 & 16'hFFE0; rb[file * 3 + 2] = b3;
            end
        end
    endtask

    task set_en;
        input v;
        begin
            @(negedge clk);
            men_we = 1; men_d = v;
            @(negedge clk);
            men_we = 0;
            ren = v;
        end
    endtask

    task check_readback;
        integer fi, k;
        reg [15:0] want;
        begin
            for (fi = 0; fi < 4; fi = fi + 1)
                for (k = 0; k < 8; k = k + 1) begin
                    rd_file = fi; rd_idx = k;
                    #1;
                    if (fi == 3 || k > 5) want = 0;
                    else if (k[0])        want = rb[fi * 3 + k / 2];
                    else                  want = rl[fi * 3 + k / 2];
                    checks = checks + 1;
                    if (rd_data !== want) begin
                        errors = errors + 1;
                        if (errors <= 20)
                            $display("READBACK MISMATCH file=%0d idx=%0d: %h, expected %h", fi, k, rd_data, want);
                    end
                end
        end
    endtask

    function [15:0] pick_lim;
        input integer unused;
        reg [31:0] rr;
        begin
            rr = $random;
            case (rr[2:0])
                3'd0: pick_lim = 16'h0000;
                3'd1: pick_lim = 16'hFFFF;
                3'd2: pick_lim = ~{rr[15:11], 11'h000};
                default: pick_lim = $random;
            endcase
        end
    endfunction

    integer i, j;

    initial begin
        for (i = 0; i < 9; i = i + 1) begin rl[i] = 0; rb[i] = 0; end
        ren = 0;
        repeat (3) @(negedge clk);
        rst = 0;

        // ---- Reset: mapping off, identity below >F800, TPCS above ----
        if (map_en !== 1'b0) begin errors = errors + 1; $display("map_en not 0 after reset"); end
        expect_pa(16'h0000, 0, 21'h000000, 0);
        expect_pa(16'hF7FE, 1, 21'h00F7FE, 0);
        expect_pa(16'hF800, 0, 21'h1FF800, 0);
        expect_pa(16'hFFFC, 1, 21'h1FFFFC, 0);     // mapping off: TPCS for any file
        check_readback;

        // ---- Mapping on with zero map files: identity, every limit >FFFF ----
        set_en(1);
        expect_pa(16'h1234, 0, 21'h001234, 0);
        expect_pa(16'hF800, 0, 21'h1FF800, 0);     // map 0: TPCS
        expect_pa(16'hF800, 1, 21'h00F800, 0);     // map 1: mapped normally
        expect_pa(16'hFFFE, 2, 21'h00FFFE, 0);

        // ---- Asm Ref example: >1100 with B2 = >188F -> >0322E0 ----
        // L1 = ~>101F: segment 1 is >0000->101F; L2 = 0: segment 2 is the rest.
        load_file(1, 16'hEFE0, 16'h0100, 16'h0000, 16'h188F, 16'h0000, 16'h0000);
        expect_pa(16'h1100, 1, 21'h0322E0, 0);
        expect_pa(16'h101E, 1, 21'h00301E, 0);     // segment 1: >0100<<5 + >101E
        expect_pa(16'h1020, 1, 21'h032200, 0);     // first address of segment 2: >311E0 + >1020
        expect_pa(16'h1100, 0, 21'h001100, 0);     // map 0 untouched

        // ---- Limit masking: low five bits dropped, read back as 0 ----
        load_file(2, 16'hFFFF, 16'hFFFF, 16'h801F, 16'h0001, 16'h7FFF, 16'h0002);
        check_readback;
        // L1 = >FFE0 -> ~ = >001F: segment 1 is >0000->001F
        expect_pa(16'h001E, 2, 21'h1FFFFE, 0);     // >FFFF<<5 + >1E, wraps at 21 bits
        // L2 = >8000 -> ~ = >7FFF: segment 2 is >0020->7FFF
        expect_pa(16'h7FFE, 2, 21'h00801E, 0);
        // L3 = >7FE0 -> ~ = >801F: segment 3 ends at >801F; above it, mapping error
        expect_pa(16'h801E, 2, 21'h00805E, 0);
        expect_pa(16'h8020, 2, 21'h000000, 1);
        expect_pa(16'hFFFE, 2, 21'h000000, 1);
        // map code 3 is a physical access (990/12 SLSP), never a mapping error
        expect_pa(16'h0000, 3, 21'h000000, 0);   // mf = 3 is physical (SLSP), not an error

        // ---- Staging: writes without commit don't change any file ----
        @(negedge clk);
        ld_we = 1; ld_idx = 1; ld_data = 16'h5555;
        @(negedge clk);
        ld_we = 0;
        expect_pa(16'h1100, 1, 21'h0322E0, 0);
        check_readback;
        // Commit to file 3 is ignored.
        @(negedge clk); ld_commit = 1; ld_file = 3;
        @(negedge clk); ld_commit = 0;
        check_readback;

        // ---- Mapping off again: map files kept, translation is identity ----
        set_en(0);
        expect_pa(16'h1100, 1, 21'h001100, 0);
        expect_pa(16'h8020, 2, 21'h008020, 0);
        set_en(1);
        expect_pa(16'h1100, 1, 21'h0322E0, 0);

        // ---- mf = 3: physical, mapping on or off, no TPCS window ----
        ph = 5'h15;
        expect_pa(16'hF810, 3, 21'h15F810, 0);
        check_xlate(16'h1234, 3);
        set_en(0);
        expect_pa(16'hFFFE, 3, 21'h15FFFE, 0);
        check_xlate(16'hF800, 3);
        set_en(1);
        ph = 5'h00;

        // ---- Random ----
        for (i = 0; i < 2000; i = i + 1) begin
            j = $random;
            if (j[3:0] == 0)
                set_en(j[4] | j[5]);
            else if (j[3:0] < 4)
                load_file(j[5:4] == 3 ? 2'd0 : j[5:4], pick_lim(0), $random,
                          pick_lim(0), $random, pick_lim(0), $random);
            for (j = 0; j < 50; j = j + 1)
                check_xlate($random, ($random & 1) ? 2'd0 : (($random & 1) ? 2'd1 : 2'd2));
        end
        check_readback;

        // ---- Reset clears everything ----
        @(negedge clk); rst = 1;
        @(negedge clk); rst = 0;
        for (i = 0; i < 9; i = i + 1) begin rl[i] = 0; rb[i] = 0; end
        ren = 0;
        if (map_en !== 1'b0) begin errors = errors + 1; $display("map_en not 0 after second reset"); end
        check_readback;

        // ---- TIM99610 mode (decision 81) ----
        // The 990 map files must survive: remember a translation first.
        set_en(1);
        load_file(1, 16'h0000, 16'h188F, 16'h0000, 16'h0000, 16'h0000, 16'h0000);
        p610 = 1;
        // registers: write all 16 through the direct port, n = {file[0], idx}
        for (n6 = 0; n6 < 16; n6 = n6 + 1) begin
            pg[n6] = $random;
            @(negedge clk);
            dw_we = 1; ld_file = {1'b0, n6[3]}; ld_idx = n6[2:0]; ld_data = {4'hF, pg[n6]};
            @(negedge clk);
            dw_we = 0;
        end
        for (n6 = 0; n6 < 16; n6 = n6 + 1) begin
            rd_file = {1'b0, n6[3]}; rd_idx = n6[2:0];
            #1;
            checks = checks + 1;
            if (rd_data !== {4'h0, pg[n6]}) begin
                errors = errors + 1;
                $display("610 READBACK FAIL n=%0d: %h, expected %h", n6, rd_data, {4'h0, pg[n6]});
            end
        end
        // translation: random addresses, both PSEL states, mapping on and off
        for (n6 = 0; n6 < 4000; n6 = n6 + 1) begin
            a6 = $random;
            w6 = $random;
            if (n6 == 2000) set_en(0);
            if (n6 == 3000) set_en(1);
            la = a6; mf = w6[1:0];
            #1;
            checks = checks + 1;
            if (!map_en || mf != 2'd1)  xpa = {5'b0, a6};
            else if (pg[a6[15:12]][11:9] != 3'd0) xpa = 21'h100000;
            else xpa = {pg[a6[15:12]][8:0], a6[11:0]};
            if (pa !== xpa || err !== 1'b0) begin
                errors = errors + 1;
                if (errors <= 20)
                    $display("610 FAIL la=%h mf=%0d men=%b: pa=%h err=%b, expected %h",
                             a6, mf, map_en, pa, err, xpa);
            end
        end
        // directed: a register with frame >123 maps page 5 to >123xxx
        @(negedge clk); dw_we = 1; ld_file = 0; ld_idx = 5; ld_data = 16'h0123;
        @(negedge clk); dw_we = 0;
        expect_pa(16'h5ABC, 1, 21'h123ABC, 0);
        expect_pa(16'h5ABC, 0, 21'h005ABC, 0);
        @(negedge clk); dw_we = 1; ld_file = 0; ld_idx = 5; ld_data = 16'h0E00;
        @(negedge clk); dw_we = 0;
        expect_pa(16'h5ABC, 1, 21'h100000, 0);     // frame past the 21-bit space
        // ---- TIM99610 options (decision 83) ----
        // D page 5: valid, frame >020; I page 5: frame >031; page 6: not
        // valid; page 7: write protected
        w610(2'd0, 3'd5, 16'h0020);
        w610(2'd2, 3'd5, 16'h0031);
        w610(2'd0, 3'd6, 16'h8040);
        w610(2'd0, 3'd7, 16'h4050);
        // options off: the plain 610 (bits 0-1 stored, not used, read 0)
        expect_x(16'h5ABC, 0, 0, 0, 21'h020ABC, 0);
        expect_x(16'h5ABC, 0, 1, 0, 21'h020ABC, 0);
        expect_x(16'h6000, 0, 0, 0, 21'h040000, 0);
        expect_x(16'h7000, 1, 0, 0, 21'h050000, 0);
        expect_rd(2'd0, 3'd6, 1'b0, 16'h0040);
        // PROT
        xm = 4'b0001;
        expect_rd(2'd0, 3'd6, 1'b0, 16'h8040);
        expect_rd(2'd0, 3'd7, 1'b0, 16'h4050);
        expect_x(16'h6000, 0, 0, 0, 21'h040000, 1);
        expect_x(16'h7000, 0, 0, 0, 21'h050000, 0);
        expect_x(16'h7000, 1, 0, 0, 21'h050000, 1);
        expect_x(16'h5ABC, 1, 1, 0, 21'h020ABC, 0);    // IDS off: fetch from the D set
        mf = 0; la = 16'h6000; #1;                      // unmapped: no fault
        checks = checks + 1;
        if (err !== 1'b0) begin errors = errors + 1; $display("X FAIL: fault while unmapped"); end
        // the fault registers: a write to page 7, then a fetch from page 6
        fault(16'h7123, 1, 0, 0);
        expect_rd(2'd0, 3'd0, 1'b1, 16'h7123);
        expect_rd(2'd0, 3'd1, 1'b1, 16'h6000);         // >4000 WP + >2000 write
        fault(16'h6FFE, 0, 1, 0);
        expect_rd(2'd0, 3'd0, 1'b1, 16'h6FFE);
        expect_rd(2'd0, 3'd1, 1'b1, 16'h9000);         // >8000 NV + >1000 fetch
        // IDS: fetches from the I set, data from the D set
        xm = 4'b0011;
        expect_x(16'h5ABC, 0, 1, 0, 21'h031ABC, 0);
        expect_x(16'h5ABC, 0, 0, 0, 21'h020ABC, 0);
        expect_x(16'h5ABC, 0, 0, 1, 21'h020ABC, 0);    // LDS/LDD, LDI off: D set
        expect_rd(2'd2, 3'd5, 1'b0, 16'h0031);
        expect_x(16'h6000, 0, 1, 0, 21'h000000, 0);    // I page 6 is valid (all zero)
        // LDI: LDS/LDD operands reach the I set
        xm = 4'b0111;
        expect_x(16'h5ABC, 0, 0, 1, 21'h031ABC, 0);
        expect_x(16'h5ABC, 0, 0, 0, 21'h020ABC, 0);
        xm = 4'b0001;                                    // without IDS, LDS/LDD use the D set
        fault(16'h6004, 0, 0, 1);
        expect_rd(2'd0, 3'd1, 1'b1, 16'h8400);         // >8000 NV + >0400 long distance
        // MSV (decision 85): the supervisor set, at >9FE0 (rd_hi, file 2-3)
        w610s(1'b0, 3'd0, 16'h0123);
        w610s(1'b0, 3'd5, 16'h8077);                   // page 5: not valid
        w610s(1'b1, 3'd7, 16'h40FF);                   // page 15: write protected
        xm = 4'b0000;
        expect_s(16'h0ABC, 0, 0, 0, 21'h000ABC, 0);    // MSV off: unmapped
        expect_rd(2'd2, 3'd0, 1'b1, 16'h0123);         // the readback is there anyway
        expect_rd(2'd0, 3'd0, 1'b1, 16'h6004);         // file 0 with rd_hi: still the fault address
        expect_rd(2'd2, 3'd0, 1'b0, 16'h0000);         // the I set's register 0 is unchanged
        xm = 4'b1000;
        expect_s(16'h0ABC, 0, 0, 0, 21'h123ABC, 0);
        expect_s(16'h0ABC, 0, 1, 0, 21'h123ABC, 0);
        expect_s(16'h0004, 0, 0, 1, 21'h000004, 0);    // a vector fetch passes through
        expect_s(16'h5000, 0, 0, 0, 21'h077000, 0);    // NV ignored without PROT
        expect_x(16'h5ABC, 0, 0, 0, 21'h020ABC, 0);    // the user still has the D set
        xm = 4'b1011;                                   // with PROT and IDS
        expect_s(16'h5000, 0, 0, 0, 21'h077000, 1);
        expect_s(16'hF000, 0, 0, 0, 21'h0FF000, 0);
        expect_s(16'hF000, 1, 0, 0, 21'h0FF000, 1);
        expect_s(16'h0ABC, 0, 1, 0, 21'h123ABC, 0);    // supervisor fetches: not the I set
        expect_rd(2'd3, 3'd7, 1'b1, 16'h40FF);
        @(negedge clk); la = 16'hF002; mf = 0; we = 1; acc = 1;
        @(negedge clk); acc = 0; we = 0; mf = 1;
        expect_rd(2'd0, 3'd1, 1'b1, 16'h6200);         // >4000 WP + >2000 write + >0200 supervisor
        xm = 4'b0000;
        // back to the 990 mode: map file 1 is as it was
        p610 = 0;
        expect_pa(16'h1100, 1, 21'h0322E0, 0);

        $display("tb_mapper: %0d checks, %0d errors", checks, errors);
        if (errors == 0) $display("PASS");
        else             $display("FAIL");
        $finish;
    end

endmodule

`default_nettype wire
