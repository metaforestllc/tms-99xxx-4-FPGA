`timescale 1ns / 1ps
`default_nettype none
// mapper.v - 990 segment mapper (RTL 1, docs/rtl1-core-spec.md §8).
//
// Three map files (0, 1, 2), each L1 B1 L2 B2 L3 B3. Physical addresses are
// 21 bits (the 990 space, decision 37; RTL 1 supports PA_W = 21 only).
//
// Translation (combinational), for logical byte address la and map file mf:
//   TPCS window: with mapping off, or with map file 0, la >= >F800 goes to
//     >1F0000 + la (>1FF800->1FFFFF), the TILINE peripheral control space,
//     whatever the limit registers say. With map file 1 or 2 such addresses
//     are mapped like any other.
//   Mapping off: pa = la (with the TPCS rule above).
//   Mapping on: segment 1 if la[15:5] <= ~L1[15:5], else segment 2 if
//     <= ~L2[15:5], else segment 3 if <= ~L3[15:5], else mapping error.
//     pa = (Bs << 5) + la, truncated to 21 bits.
//   nowin (the 99115A, decision 74): no TPCS window; la >= >F800 is
//     translated like any other address.
//   mf = 3: a physical address, pa = {ph, la}, no TPCS rule and no error
//     (the 990/12 SLSP instruction, spec §6.7), with PHYS = 1. PHYS = 0
//     (a build without the 990/12 instructions, where the core never sends
//     mf = 3) leaves this logic out, as it lengthened the memory path at
//     120 MHz; mf = 3 then has no defined result.
// The TPCS rule and the limit test follow sim990 3.6.0 (simops.c mapaddr);
// the bias arithmetic is checked against the Asm Ref example (>1100 with
// B2 = >188F maps to >0322E0).
//
// Loading (LMF, LDS, LDD): the core writes the six words it reads into a
// staging buffer (ld_we, ld_idx 0-5 in L1 B1 L2 B2 L3 B3 order), then pulses
// ld_commit with the target file. The map file changes all at once, so the
// six reads are all translated through the map as it was before the
// instruction, and a read that faults leaves the map file unchanged.
// Limit words keep bits 0-10 only (>FFE0, read back with bits 11-15 = 0), as on the 10A (sim990 keeps the
// 990/12 protection bits too; they are not in RTL 1).
//
// Direct write (decision 71: the 99115A's map-chip registers, spec §8.6):
// dw_we writes word ld_idx (0-5, load order) of file ld_file at once, with
// no staging. Only the core's parallel LDCR uses it.
//
// TIM99610 mode (p610: the 99115A's mapper setting 1, decision 81,
// docs/mapper99.md): 16 page registers of 12 bits, register n written by
// dw_we and read back with n = {ld_file[0], ld_idx} ({rd_file[0], rd_idx}),
// the frame in data bits 11:0 (TI bits 4-15). With mapping on and mf = 1
// (PSEL low: ST8 = 1, or the other file under LDS/LDD) pa = frame of
// register la[15:12], << 12, | la[11:0]; otherwise pa = la. No mapping
// errors. The frame is 24 bits of address; this RTL's physical space is 21,
// so a frame with bits 11:9 set goes to >100000, where nothing answers (a
// TILINE timeout). The 990 map files are untouched in this mode.
//
// TIM99610 options (decision 83, docs/mapper99.md §6; under p610 only,
// xm = {LDI, IDS, PROT} from >7F40 bits 6-4):
//   Each register also keeps TI bits 0 (not valid, >8000) and 1 (write
//   protect, >4000); they read back only while PROT is on, so a 610
//   program that writes bits 0-3 still reads 0 there. A second set of 16
//   registers (written and read with ld_file[1] = 1: CRU >9FA0->9FBE) maps
//   instruction fetches and immediates (kind IAQ/IOP: ifetch) while IDS is
//   on, and LDS/LDD operand accesses (ldx) too while LDI is on; everything
//   else uses the first set.
//   PROT: a mapped access (mapping on, mf = 1) through a register with
//   bit 0 set, or a write through one with bit 1 set, is a mapping error
//   (err; error bit 11, level 2, as the 990 mapper's).
//   MSV (decision 85, xm[3]): a third set of 16 registers (rd_hi and
//   ld_file[1]: CRU >9FE0->9FFE) maps supervisor accesses (mapping on,
//   mf = 0), except vector fetches (vec: kind INTA), which pass through so
//   reset and interrupts work before the kernel loads it. PROT checks it
//   too. Restartable faults (decision 85, >7F40 bit 8) are the core's.
//   Fault registers (read only; rd_hi = 1: CRU >9FC0 and >9FC2): the
//   logical address of the last fault, and its status: >8000 not valid,
//   >4000 write protect, >2000 a write, >1000 an instruction fetch or
//   immediate, >0800 through the second set, >0400 through the LDS/LDD
//   map, >0200 through the supervisor set. A hard reset clears them; acc (the core's request) latches them.
//
// Readback: rd_idx 0-5 in load order (the 99115A's parallel STCR).
// Not modelled: the 990/10 mapper's latch registers (sim990 STCR >1FA0
// selects 6 and 7); V6 doesn't use them.

module mapper #(
    parameter PHYS = 1                  // mf = 3 is a physical address (the core's ISA12)
) (
    input  wire        clk,
    input  wire        rst,
    // translation
    input  wire [15:0] la,
    input  wire [1:0]  mf,
    input  wire [4:0]  ph,              // mf = 3: physical address bits 20-16
    output reg  [20:0] pa,
    output reg         err,
    output wire        tpcs,
    // map enable (CRU >1FA0 bit 3)
    input  wire        men_we,
    input  wire        men_d,
    output reg         map_en,
    input  wire        nomap,           // 99115A mapper "none" (decision 73): mapping stays off
    input  wire        nowin,           // 99115A (decision 74): no TPCS window
    input  wire        p610,            // 99115A mapper 1 (decision 81): the TIM99610 mode
    input  wire [3:0]  xm,              // its options (decisions 83, 85): {MSV, LDI, IDS, PROT}
    input  wire        vec,             // a vector fetch (kind INTA): never through the supervisor set
    input  wire        acc,             // the core's request: latch a fault
    input  wire        we,              // the access is a write
    input  wire        ifetch,          // an instruction fetch or immediate (IAQ, IOP)
    input  wire        ldx,             // an operand access through the LDS/LDD map
    // map file load
    input  wire        ld_we,
    input  wire [2:0]  ld_idx,
    input  wire [15:0] ld_data,
    input  wire        ld_commit,
    input  wire [1:0]  ld_file,
    input  wire        dw_we,           // direct write of one word (ld_file, ld_idx, ld_data)
    // readback
    input  wire [1:0]  rd_file,
    input  wire [2:0]  rd_idx,
    input  wire        rd_hi,           // TIM99610: the fault registers, or with file bit 1 the supervisor set
    output reg  [15:0] rd_data
);

    // Storage, flat so combinational reads don't depend on whole arrays.
    // Read with part-selects inside the always blocks, not through functions:
    // @(*) does not see variables that are read only inside a called function.
    // Entry k = 3 * file + seg (seg 0-2). Limits keep only bits 15:5.
    reg [9*11-1:0] limv;    // entry k at [11*k +: 11]
    reg [9*16-1:0] biav;    // entry k at [16*k +: 16]
    reg [3*11-1:0] stgl;    // staging limits L1 L2 L3 (bits 15:5)
    reg [3*16-1:0] stgb;    // staging biases B1 B2 B3
    reg [16*14-1:0] pgv;    // TIM99610 page registers, n at [14*n +: 14]: {NV, WP, frame}
    reg [16*14-1:0] pgi;    // the instruction set (decision 83)
    reg [16*14-1:0] pgs;    // the supervisor set (decision 85)
    reg [15:0]      fadr;   // last fault: logical address
    reg [6:0]       fst;    // and its status, TI bits 0-6
    integer        f, s;    // direct-write loops (constant bounds)

    function [3:0] base;
        input [1:0] file;
        begin
            base = {2'b00, file} + {1'b0, file, 1'b0};   // 3 * file
        end
    endfunction

    always @(posedge clk) begin
        if (rst) begin
            map_en <= 1'b0;
            limv   <= {9*11{1'b0}};
            biav   <= {9*16{1'b0}};
            stgl   <= {3*11{1'b0}};
            stgb   <= {3*16{1'b0}};
            pgv    <= {16*14{1'b0}};
            pgi    <= {16*14{1'b0}};
            pgs    <= {16*14{1'b0}};
        end else begin
            if (men_we)
                map_en <= men_d;
            if (ld_we && ld_idx < 3'd6) begin
                if (ld_idx[0])
                    stgb[16*ld_idx[2:1] +: 16] <= ld_data;
                else
                    stgl[11*ld_idx[2:1] +: 11] <= ld_data[15:5];
            end
            // one fixed slot per map file: a decode, not a shifter indexed
            // by 3 * file (which was a critical path)
            if (ld_commit && ld_file == 2'd0) begin
                limv[ 0 +: 33] <= stgl;
                biav[ 0 +: 48] <= stgb;
            end
            if (ld_commit && ld_file == 2'd1) begin
                limv[33 +: 33] <= stgl;
                biav[48 +: 48] <= stgb;
            end
            if (ld_commit && ld_file == 2'd2) begin
                limv[66 +: 33] <= stgl;
                biav[96 +: 48] <= stgb;
            end
            for (f = 0; f < 3; f = f + 1)
                for (s = 0; s < 3; s = s + 1)
                    if (dw_we && !p610 && ld_file == f[1:0] && ld_idx[2:1] == s[1:0]) begin
                        if (ld_idx[0])
                            biav[16*(3*f+s) +: 16] <= ld_data;
                        else
                            limv[11*(3*f+s) +: 11] <= ld_data[15:5];
                    end
            if (dw_we && p610 && !rd_hi && !ld_file[1])
                pgv[14*{ld_file[0], ld_idx} +: 14] <= {ld_data[15:14], ld_data[11:0]};
            if (dw_we && p610 && !rd_hi && ld_file[1])
                pgi[14*{ld_file[0], ld_idx} +: 14] <= {ld_data[15:14], ld_data[11:0]};
            if (dw_we && p610 && rd_hi && ld_file[1])
                pgs[14*{ld_file[0], ld_idx} +: 14] <= {ld_data[15:14], ld_data[11:0]};
        end
    end

    wire mf3 = (PHYS != 0) && (mf == 2'd3);
    wire men = map_en && !nomap;        // mapping in effect
    assign tpcs = (la[15:11] == 5'b11111) && !mf3 && !nowin && (!men || mf == 2'd0);

    // Translation. The file's three limits and biases are picked by a
    // plain 3-way select on mf, not indexed by 3 * mf.
    reg [32:0] fl;          // L1 L2 L3
    reg [47:0] fb;          // B1 B2 B3
    reg [15:0] bsel;
    reg        in1, in2, in3;
    reg [13:0] ent;         // TIM99610: the register la[15:12] selects
    wire [11:0] frame = ent[11:0];
    wire s_on   = p610 && men && mf == 2'd0 && xm[3] && !vec;  // the supervisor set
    wire use_i  = !s_on && xm[1] && (ifetch || (ldx && xm[2]));
    wire p_on   = p610 && men && (mf == 2'd1 || s_on);  // a mapped 610 access
    wire pnv    = p_on && xm[0] && ent[13];
    wire pwp    = p_on && xm[0] && ent[12] && we;
    wire pfault = pnv || pwp;

    always @(*) begin
        case (mf)
            2'd0:    begin fl = limv[ 0 +: 33]; fb = biav[ 0 +: 48]; end
            2'd1:    begin fl = limv[33 +: 33]; fb = biav[48 +: 48]; end
            2'd2:    begin fl = limv[66 +: 33]; fb = biav[96 +: 48]; end
            default: begin fl = 33'd0;          fb = 48'd0;          end
        endcase
        in1  = 1'b0;
        in2  = 1'b0;
        in3  = 1'b0;
        bsel = 16'h0000;
        if (!mf3) begin
            in1 = la[15:5] <= ~fl[ 0 +: 11];
            in2 = la[15:5] <= ~fl[11 +: 11];
            in3 = la[15:5] <= ~fl[22 +: 11];
            if (in1)      bsel = fb[ 0 +: 16];
            else if (in2) bsel = fb[16 +: 16];
            else          bsel = fb[32 +: 16];
        end

        ent = s_on ? pgs[14*la[15:12] +: 14] : use_i ? pgi[14*la[15:12] +: 14] : pgv[14*la[15:12] +: 14];
        err = 1'b0;
        if (p610) begin
            pa = !p_on ? {5'b00000, la} :
                 (frame[11:9] != 3'd0) ? 21'h100000 : {frame[8:0], la[11:0]};
            err = pfault;
        end
        else if (mf3)
            pa = {ph, la};
        else if (tpcs)
            pa = {5'b11111, la};
        else if (!men)
            pa = {5'b00000, la};
        else begin
            pa  = {bsel, 5'b00000} + {5'b00000, la};
            err = !(in1 || in2 || in3);
        end
    end

    // The last fault (decision 83).
    always @(posedge clk) begin
        if (rst) begin
            fadr <= 16'h0000;
            fst  <= 7'd0;
        end else if (acc && pfault) begin
            fadr <= la;
            fst  <= {pnv, pwp, we, ifetch, use_i, ldx, s_on};
        end
    end

    // Readback.
    wire [3:0] rk = base(rd_file) + {2'b00, rd_idx[2:1]};
    reg  [13:0] rd_ent;

    always @(*) begin
        rd_data = 16'h0000;
        rd_ent  = 14'd0;
        if (p610) begin
            rd_ent  = (rd_hi && rd_file[1]) ? pgs[14*{rd_file[0], rd_idx} +: 14] :
                      rd_file[1] ? pgi[14*{rd_file[0], rd_idx} +: 14] : pgv[14*{rd_file[0], rd_idx} +: 14];
            if (rd_hi && !rd_file[1])
                rd_data = rd_idx[0] ? {fst, 9'd0} : fadr;
            else
                rd_data = {xm[0] ? rd_ent[13:12] : 2'b00, 2'b00, rd_ent[11:0]};
        end
        else if (rd_file != 2'd3 && rd_idx < 3'd6) begin
            if (rd_idx[0])
                rd_data = biav[16*(rk) +: 16];
            else
                rd_data = {limv[11*(rk) +: 11], 5'b00000};
        end
    end

endmodule

`default_nettype wire
