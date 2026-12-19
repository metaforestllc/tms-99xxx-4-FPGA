`timescale 1ns / 1ps
`default_nettype none
// core.v - TMS99105A-in-FPGA CPU core, RTL 1: 990/10A personality
// (docs/rtl1-core-spec.md §4-§8).
//
// Phase 1 multi-cycle core: one memory or CRU request at a time, no prefetch,
// no workspace cache (every register access is a memory cycle, kind WS).
// Behaviour is ISA-exact; timing is not cycle-exact (decision 47).
//
// Structure: one state machine. Memory and CRU accesses are "calls": a state
// loads the request registers and a return state, S_MEM/S_CRU waits for the
// acknowledge and then continues at the return state. Operand addresses are
// evaluated by the S_EA states (also a call with a return state).
//
// Bit numbering: Verilog [15:0], bit 15 = TI bit 0. ST bits by TI number:
//   ST0 L> [15]  ST1 A> [14]  ST2 EQ [13]  ST3 C [12]  ST4 OV [11]  ST5 OP [10]
//   ST6 X [9]  ST7 PR [8] (1 = user)  ST8 MF [7]  ST9 [6]  ST10 OVI [5]
//   ST11 XOP/Macrostore [4]  ST12-15 mask [3:0]
//
// Choices taken from sim990 3.6.0 where the spec leaves them open are marked
// "sim990"; they are listed in docs/rtl1-core-spec.md §17.2.

module core #(
    // 990/12 instruction set (decision 66): 0 leaves it out of the build; with
    // 1 it runs while isa12 is high (personality code 1), otherwise its
    // opcodes stay illegal. The 99115A personality (isa99) uses the same
    // logic, so it needs ISA12 = 1 too.
    parameter ISA12 = 0,
    // Floating point with ISA12 = 1 (spec §6.8): 0 leaves the FPU out, for
    // the T20 image (spec §17.35). The floating-point opcodes are then
    // illegal (MID on the 99115A); XIT, which needs no FPU, stays a no-op.
    parameter FPU = 1
) (
    input  wire        clk,
    input  wire        rst,
    // memory port (§4.1)
    output reg         m_req,
    output reg         m_we,
    output reg         m_byte,
    output reg  [15:0] m_la,
    output reg  [15:0] m_wdata,
    output reg  [3:0]  m_kind,
    output reg  [1:0]  m_map,
    output reg  [4:0]  m_ph,            // m_map = 3: physical address bits 20-16 (990/12 SLSP)
    output reg         m_ldx,           // an operand access through the LDS/LDD map (decision 83)
    input  wire [15:0] m_rdata,
    input  wire        m_ack,
    input  wire        m_err,
    input  wire        m_tlto,      // with m_ack: no memory (TILINE timeout); data invalid
    // CRU port (§4.2)
    output reg         c_req,
    output reg         c_we,
    output reg  [14:0] c_addr,
    output reg  [4:0]  c_cnt,
    output reg  [15:0] c_wdata,
    output wire        c_priv,
    input  wire [15:0] c_rdata,
    input  wire        c_ack,
    // interrupts (§4.3)
    input  wire [3:0]  irq_lvl,     // highest-priority pending level from intctl
    input  wire        irq_pend,
    input  wire        nmi_pend,
    output reg         irq_ack,     // pulse when a maskable level from intctl is taken
    output reg  [3:0]  irq_ack_lvl,
    output reg         nmi_ack,     // pulse when NMI is taken
    output reg         restart,     // pulse when NMI is taken, from the pin or LREX:
                                    // crusys applies the pending personality (§10.4)
    input  wire        err_irq,     // error register: any of bits 4-15 set (level 2);
                                    // must follow an err_* pulse by at most one cycle
    // error flags to the error register (one-cycle pulses)
    output reg         err_privop,
    output reg         err_illop,
    output reg         err_map,
    output reg         err_af,
    output reg         err_so,          // stack overflow (990/12 POPS PSHS MVSK)
    // metaregister bits used by RTL 1 (§10.4)
    input  wire        meta_cruin990,
    // personality (§10.4): 990/12 active (code 1)
    input  wire        isa12,
    // personality (§10.4): 990/10 active (code 2): the set-B instructions
    // (BIND DIVS MPYS LST LWP; Asm Ref §3.5.3) take the illegal-opcode error
    input  wire        isa10,
    // personality (§10.4): 99115A active (code 4; decision 69, spec §6.9):
    // the 99105A and 99110A instruction sets, other opcodes MID
    input  wire        isa99,
    input  wire        p610,            // 99115A mapper 1: the TIM99610's registers (decision 81)
    input  wire        rf_on,           // 99115A restartable faults, >7F40 bit 8 (decision 85)
    // Macrostore (decision 77, spec §6.10): ms_on is MID mode 1 under code
    // 4; the Macrostore RAM sits in crusys, one-cycle request, ms_ack one
    // cycle later with the data
    input  wire        ms_on,
    output reg         ms_req,
    output reg         ms_we,
    output reg  [15:0] ms_a,
    output reg  [15:0] ms_wd,
    input  wire [15:0] ms_rdata,
    input  wire        ms_ack,
    // mapper load (staging words, then commit)
    output reg         ml_we,
    output reg  [2:0]  ml_idx,
    output reg  [15:0] ml_data,
    output reg         ml_commit,
    output reg  [1:0]  ml_file,
    output reg         ml_hi,           // 99115A TIM99610 window: CRU >9FC0->9FC2 (decision 83)
    output reg         ml_dw,           // 99115A: write word ml_idx of file ml_file at once
    input  wire [15:0] ml_rdata,        // the mapper's word ml_idx of file ml_file
    // status
    output wire        idle,
    // debug: dbg_start is high for one cycle per instruction, before it does
    // anything, with the state the instruction starts from
    output wire        dbg_start,
    output wire        dbg_retire,
    output wire [15:0] dbg_pc,
    output wire [15:0] dbg_ir,
    output wire [15:0] dbg_wp,
    output wire [15:0] dbg_st
);

`include "alu_ops.vh"
`include "muldiv_ops.vh"
`include "core_kinds.vh"

    // External-instruction CRU bit addresses (CRU address / 2). Tentative
    // (spec §6.6): >1EC4 IDLE, >1EC6 RSET, >1EC8 CKON, >1ECA CKOF, >1ECE LREX.
    localparam [14:0] XI_IDLE = 15'h0F62, XI_RSET = 15'h0F63, XI_CKON = 15'h0F64,
                      XI_CKOF = 15'h0F65, XI_LREX = 15'h0F67;

    // ------------------------------------------------------------------
    // States
    // ------------------------------------------------------------------
    localparam [7:0]
        S_RESET = 8'd0,  S_BOUND = 8'd1,  S_IF    = 8'd2,  S_DECODE = 8'd3,
        S_MEM   = 8'd4,  S_CRU   = 8'd5,
        S_EA    = 8'd6,  S_EA1   = 8'd7,  S_EA2   = 8'd8,  S_EA2B  = 8'd9,
        S_EA3   = 8'd10, S_EA3B  = 8'd11,
        S_F1S   = 8'd12, S_F1SV  = 8'd13, S_F1D   = 8'd14, S_F1DV  = 8'd15,
        S_ALU   = 8'd16, S_END   = 8'd17,
        S_CS0   = 8'd18, S_CS1   = 8'd19, S_CS2   = 8'd20, S_CS3   = 8'd21,
        S_CS4   = 8'd22, S_CS5   = 8'd23, S_CS6   = 8'd24,
        S_MDS   = 8'd25, S_MD1   = 8'd26, S_MD2   = 8'd27, S_MDW   = 8'd28,
        S_MDW2  = 8'd29, S_MDE   = 8'd30,
        S_CRM1  = 8'd31, S_CRM1B = 8'd32, S_CRM2  = 8'd33, S_CRM3  = 8'd34,
        S_CRM4  = 8'd35,
        S_CRB1  = 8'd36, S_CRB2  = 8'd37,
        S_SH1   = 8'd38, S_SH2   = 8'd39,
        S_F6A   = 8'd40, S_F6B   = 8'd41, S_X1    = 8'd42, S_BL2   = 8'd43,
        S_BIND2 = 8'd44,
        S_LD    = 8'd45, S_LD1   = 8'd46,
        S_IM1   = 8'd47, S_IM2   = 8'd48,
        S_LMF1  = 8'd49, S_CTL2  = 8'd50,
        S_RT1   = 8'd51, S_RT2   = 8'd52, S_RT3   = 8'd53,
        S_LST1  = 8'd54, S_LWP1  = 8'd55, S_CRM5  = 8'd56, S_ERRW  = 8'd57,
        // 990/12 (core12.vh)
        S_XW    = 8'd58, S_LIM1  = 8'd59, S_MOVA1 = 8'd60, S_MOVA2 = 8'd61,
        S_RJ1   = 8'd62, S_RJ2   = 8'd63,
        S_BK1   = 8'd64, S_BK2   = 8'd65, S_BK3   = 8'd66, S_BK4   = 8'd67,
        S_BK5   = 8'd68,
        S_TMB1  = 8'd69, S_TMB2  = 8'd70, S_TMB3  = 8'd71, S_TMB4  = 8'd72,
        S_TMB5  = 8'd73,
        S_MLDB  = 8'd74, S_MC1   = 8'd75, S_MEA2  = 8'd76, S_MEA3  = 8'd77,
        S_MLD   = 8'd78, S_MLD1  = 8'd79, S_MOP   = 8'd80, S_MSER  = 8'd81,
        S_MWD   = 8'd82, S_MWD1  = 8'd83, S_MST   = 8'd84, S_MST1  = 8'd85,
        S_MFIN  = 8'd86, S_BD2   = 8'd87, S_BD3   = 8'd88, S_DB1   = 8'd89,
        S_DB2   = 8'd90, S_DB3   = 8'd91,
        // 990/12 strings (format 12)
        S_SR0   = 8'd92, S_SR1   = 8'd93, S_SR2   = 8'd94, S_SR3   = 8'd95,
        S_SR4   = 8'd96, S_SS0   = 8'd97, S_SQ0   = 8'd98, S_SQ1   = 8'd99,
        S_SK1   = 8'd100, S_SK2  = 8'd101, S_SK3  = 8'd102, S_SCR  = 8'd103,
        S_STG   = 8'd104, S_STG1 = 8'd105, S_STG2 = 8'd106, S_SGO  = 8'd107,
        S_SL    = 8'd108, S_SB1  = 8'd109, S_SB2  = 8'd110, S_SNX  = 8'd111,
        S_SF    = 8'd112, S_SCK  = 8'd113, S_SI0  = 8'd114, S_SI1  = 8'd115,
        S_SI2   = 8'd116, S_SI3  = 8'd117, S_SX   = 8'd118, S_SBW  = 8'd119,
        // 990/12 list searches (format 20)
        S_LS1   = 8'd120, S_LS2  = 8'd121, S_LS3  = 8'd122, S_LS6  = 8'd123,
        S_LS7   = 8'd124, S_LS8  = 8'd125, S_LS9  = 8'd126,
        S_SGP   = 8'd127,                   // registers the stack check before S_SGO
        // 990/12 floating point
        S_FP1   = 8'd128, S_FP2  = 8'd129, S_FP3  = 8'd130, S_FP4  = 8'd131,
        S_CR1   = 8'd132, S_MM1  = 8'd133, S_PIO1  = 8'd134, S_PIO2 = 8'd135,
        S_MW    = 8'd136, S_MW2  = 8'd137,
        // 99115A Macrostore (core12.vh): entry, EVAD
        S_MSE0  = 8'd138, S_MSE1 = 8'd139, S_MSE2 = 8'd140, S_MSE3 = 8'd141,
        S_MSE4  = 8'd142, S_MSE5 = 8'd143, S_MSE6 = 8'd144, S_MSE7 = 8'd145,
        S_EV0   = 8'd146, S_EV1  = 8'd147, S_EV2  = 8'd148, S_EVF  = 8'd149,
        S_EVR   = 8'd150, S_EVP  = 8'd151, S_EVP2 = 8'd152, S_EVP3 = 8'd153,
        S_EVP4  = 8'd154, S_EVN  = 8'd155, S_EVW1 = 8'd156, S_EVW2 = 8'd157,
        S_EVW3  = 8'd158, S_EVW4 = 8'd159, S_UNDO = 8'd160;

    // Instruction classes
    localparam [4:0]
        CL_F1   = 5'd0,  CL_F3   = 5'd1,  CL_XOP  = 5'd2,  CL_LDCR = 5'd3,
        CL_STCR = 5'd4,  CL_MPY  = 5'd5,  CL_DIV  = 5'd6,  CL_JMP  = 5'd7,
        CL_CRUB = 5'd8,  CL_SHIFT= 5'd9,  CL_F6   = 5'd10, CL_BIND = 5'd11,
        CL_DIVS = 5'd12, CL_MPYS = 5'd13, CL_F8   = 5'd14, CL_LIMI = 5'd15,
        CL_LMF  = 5'd16, CL_CTL  = 5'd17, CL_LST  = 5'd18, CL_LWP  = 5'd19,
        CL_ILL  = 5'd20, CL_X12  = 5'd21;

    // 990/12 operations (x12op)
    localparam [5:0]
        X_NONE  = 6'd0,  X_STPC  = 6'd1,  X_LIM   = 6'd2,  X_EINT  = 6'd3,
        X_DINT  = 6'd4,  X_MOVA  = 6'd5,  X_SRJ   = 6'd6,  X_ARJ   = 6'd7,
        X_BLSK  = 6'd8,  X_TMB   = 6'd9,  X_TCMB  = 6'd10, X_TSMB  = 6'd11,
        // multiple precision (formats 11, 13, 21)
        X_AM    = 6'd12, X_SM    = 6'd13, X_ANDM  = 6'd14, X_ORM   = 6'd15,
        X_XORM  = 6'd16, X_SWPM  = 6'd17, X_CNTO  = 6'd18, X_LTO   = 6'd19,
        X_RTO   = 6'd20, X_NRM   = 6'd21, X_SLAM  = 6'd22, X_SRAM  = 6'd23,
        X_EP    = 6'd24, X_IOF   = 6'd25, X_INSF  = 6'd26, X_XV    = 6'd27,
        X_XF    = 6'd28, X_BDC   = 6'd29, X_DBC   = 6'd30,
        // strings (format 12)
        X_CS    = 6'd31, X_SEQB  = 6'd32, X_MOVS  = 6'd33, X_MVSR  = 6'd34,
        X_MVSK  = 6'd35, X_POPS  = 6'd36, X_PSHS  = 6'd37, X_SNEB  = 6'd38,
        X_CRC   = 6'd39, X_TS    = 6'd40,
        // list searches (format 20)
        X_SLSL  = 6'd41, X_SLSP  = 6'd42,
        // floating point: format 6 (AR..STD), format 7 (CRI..CED, XIT)
        X_FPS   = 6'd43, X_FPR   = 6'd44,
        // 99115A only (the 99110A's CR, MM; spec §6.9)
        X_CR    = 6'd45, X_MM    = 6'd46;

    // Format VI sub-operations (ir[9:6])
    localparam [3:0]
        F6_BLWP = 4'h0, F6_B    = 4'h1, F6_X    = 4'h2, F6_CLR  = 4'h3,
        F6_NEG  = 4'h4, F6_INV  = 4'h5, F6_INC  = 4'h6, F6_INCT = 4'h7,
        F6_DEC  = 4'h8, F6_DECT = 4'h9, F6_BL   = 4'hA, F6_SWPB = 4'hB,
        F6_SETO = 4'hC, F6_ABS  = 4'hD, F6_LDS  = 4'hE, F6_LDD  = 4'hF;

    // Format VIII sub-operations (ir[7:5])
    localparam [2:0]
        F8_LI = 3'd0, F8_AI = 3'd1, F8_ANDI = 3'd2, F8_ORI = 3'd3,
        F8_CI = 3'd4, F8_STWP = 3'd5, F8_STST = 3'd6, F8_LWPI = 3'd7;

    // Context-switch types
    localparam [1:0] CS_TRAP = 2'd0, CS_RESET = 2'd1, CS_BLWP = 2'd2, CS_XOP = 2'd3;

    // ALU write-back modes
    localparam WB_NONE = 1'b0, WB_EA = 1'b1;

    // ------------------------------------------------------------------
    // Registers
    // ------------------------------------------------------------------
    reg [7:0]  state, mret, ea_ret;
    reg [15:0] pc, wp, st, ir, ipc;     // ipc: address of the current instruction
    reg [15:0] ppc;                     // address of the previous instruction (an LDS/LDD prefix)
    reg [15:0] mdr;                     // data from the last memory read
    reg [15:0] cdr;                     // data from the last CRU read
    reg [4:0]  cls;
    reg [5:0]  x12op;                   // 990/12 operation (CL_X12)
    reg [15:0] ir2;                     // 990/12: second instruction word

    // 99115A Macrostore (decision 77, spec §6.10)
    reg        ms;                      // executing in Macrostore
    reg [1:0]  msx;                     // RTWP form: 0 >0381, 1 >0380, 2 >0382, 3 >0384
    reg [3:0]  msi;                     // entry-table index (word >0800 + 2*msi)
    reg [15:0] msop;                    // the opcode for R5
    reg [12:0] msr3;                    // R3 bits 3-15 (two-word opcodes)
    reg [2:0]  ldf;                     // long-distance flags as R3 bits 0-2 (DM §8.3.x)
    reg [15:0] ld_first;                // the first LDS/LDD of a sequence
    // Restartable faults (decision 85, spec §8.8): WP and ST at the start of
    // the instruction (or its LDS/LDD prefix), and up to four autoincrements
    // as {register address, old value}, undone in reverse order on a fault
    reg [15:0] iwp, ist;
    reg [63:0] ul_a, ul_v;
    reg [2:0]  ul_n;
    reg        undo;
    wire [1:0] ul_top = ul_n[1:0] - 2'd1;  // the newest entry
    reg        itrap;                   // in a trap's or reset's context switch: not restartable
    reg        ev7ws, ev8ws;            // EVAD: R7, R8 address the user's workspace
    reg        ev_sel;                  // EVAD: 0 source, 1 destination field
    reg [15:0] ev_v, ev_x, ev_sa, ev_sra;
    reg        ea_mm, ms_mm, md_mm;     // operand in main memory (in Macrostore: by base register)

    // 990/12 multiple-precision engine (core12.vh). Fields are held
    // left-aligned: byte 0 (the most significant, at the lowest address) in
    // bits 127:120, zeros below the last byte, so add, subtract, compare and
    // shifts do not depend on the byte count.
    reg [127:0] mba, mbb;               // source field, destination field
    reg [127:0] mmask;                  // ones over the source field
    reg [15:0]  msa, mda;               // field addresses
    reg         ms_reg, ms_m2, md_reg, md_m2;
    reg [4:0]   msn, mdn;               // byte counts, 1-16
    reg [3:0]   msc;                    // shift count (SLAM, SRAM)
    reg [4:0]   mi;                     // byte index in a load or store
    reg         msel;                   // load/store: 0 source (mba), 1 destination (mbb)
    reg [7:0]   mnext;                  // state after the load or store
    reg [7:0]   mcnt;                   // serial step
    reg [7:0]   mval;                   // added to the destination word
    reg [4:0]   mw;                     // field width (IOF INSF XV XF), 1-16
    reg [15:0]  mfs;                    // field bits (IOF INSF XV XF)
    reg [155:0] mbcd;                   // BDC: 39 decimal digits, units in 3:0
    reg [5:0]   mk;                     // BDC, DBC: character count
    reg         mfound;
    reg         mcy, mnz, mgt;          // word step: carry, a word not 0 (SWPM: differs), unsigned >

    // string engine (format 12)
    reg [15:0]  sn;                     // data bytes (a tagged string's tag not counted)
    reg         stg;                    // tagged string
    reg [15:0]  sck0;                   // checkpoint register on entry
    reg [15:0]  sj, sj0;                // step index, first step of this execution
    reg [15:0]  ssa, sda;               // source and destination string bases
    reg [15:0]  stos, slim, sbot;       // stack descriptor: top, limit, bottom
    reg [15:0]  sadr;                   // byte access address
    reg         ssel;                   // byte access: 0 source, 1 destination
    reg [7:0]   sret;                   // byte write: state after
    reg [7:0]   sbyte;                  // byte write data
    reg [7:0]   smb, sdb, slast, stag, sb;  // SEQB/SNEB mask, data, last masked byte; tag; CS byte
    reg [15:0]  scrc, spoly, sck_out;
    reg         sbchk;                  // CS: re-executed after an unequal byte
    reg [1:0]   sno_inc;                // no autoincrement at the end: [0] source, [1] destination

    // operand evaluation
    reg [1:0]  ea_t;
    reg [3:0]  ea_r;
    reg        ea_byte;                 // byte operand (autoincrement by 1)
    reg        ea_m2;                   // operand data through map file 2 (LDS/LDD)
    reg        ea_reg;                  // operand is a register (mode 0)
    reg [15:0] ea_ai;                   // autoincrement amount (mode 3)
    reg [15:0] ea;
    reg [15:0] sv;                      // source value (byte in bits 15:8)
    reg [15:0] dw;                      // raw word at the destination (byte merge)
    reg [15:0] t1, t2;

    // ALU inputs and write-back
    reg [4:0]  aop;
    reg        abop;
    reg [15:0] as_, ad;
    reg [3:0]  acnt;
    reg        wb;
    reg [3:0]  wkind;

    // multiply/divide
    reg        md_start;
    reg [1:0]  md_op;
    reg [15:0] md_src, md_hi, md_lo;
    reg [3:0]  md_r;

    // CRU
    reg [14:0] cra;                     // CRU bit address of the current access
    reg [4:0]  ccnt;

    // context switch
    reg [1:0]  cs_type;
    reg [15:0] cs_vec;
    reg [3:0]  cs_kind;
    reg [2:0]  cs_map;
    reg [3:0]  cs_mask;
    reg [15:0] owp, opc, ost;

    // map-file load
    reg [15:0] ld_base;
    reg [2:0]  ld_i;
    reg [1:0]  ld_file;
    reg        ld_m2;
    reg [3:0]  ld_kind;

    // flags
    reg        lds_cur, ldd_cur, lds_nxt, ldd_nxt;
    reg        inh;                     // no interrupts at the next boundary
    reg        idling;
    reg        lrex_nmi;                // NMI raised by LREX
    reg        illop_trap;              // one-shot level-2 trap for an illegal opcode
    reg        f_priv, f_ill, f_af;     // raised at the end of the instruction
    reg        f_so;                    // stack overflow (990/12 strings)
    reg        f_cw;                    // a CRU write in this instruction
    reg        abort;                   // mapping error: abandon the instruction
    reg        int_en;                  // 990/12 EINT/DINT: levels 1-15 enabled

    wire       user   = st[8] && !ms;   // Macrostore is super-privileged (DM §7.3.3.1)
    wire       x12_on = (ISA12 != 0) && isa12;   // the 990/12 instruction set is active
    wire       x99_on = (ISA12 != 0) && isa99;   // the 99115A (spec §6.9)
    // Maps: [1:0] to memsys (m_map); 3'b100 is Macrostore space (spec §6.10).
    localparam [2:0] MAP_MS = 3'b100;
    wire [2:0] umap   = {2'b00, st[7]};   // main memory: the map ST8 selects
    wire [2:0] curmap = ms ? MAP_MS : umap;
    // The map a long-distance operand goes through: the 990's map file 2
    // (LDS and LDD load it), or on the 99115A the other of files 0 and 1,
    // as the 99110A inverts PSEL (DM B.3).
    wire [2:0] ldmap  = x99_on ? {2'b00, !st[7]} : 3'd2;

    // An operand's map: a register goes with the workspace; else main
    // memory (long distance or not) or, in Macrostore, Macrostore space.
    function [2:0] opmap;
        input m2;
        input rg;
        input mm;
        begin
            opmap = rg ? curmap : !mm ? MAP_MS : m2 ? ldmap : umap;
        end
    endfunction

    // Macrostore: the registers that reach main memory as base registers,
    // by register address bits 11-14 (DM Tables 9, 10): 2 3 6-10 12-14.
    wire [15:0] MS_MMREG = 16'h77CC;
    wire [3:0]  ea_bi    = wp[4:1] + ea_r;

    assign c_priv     = user;
    assign idle       = idling;
    assign dbg_start  = (state == S_DECODE);
    assign dbg_retire = (state == S_END) && !abort;
    assign dbg_pc     = ipc;
    assign dbg_ir     = ir;
    assign dbg_wp     = wp;
    assign dbg_st     = st;

    // ------------------------------------------------------------------
    // ALU, jump condition, multiply/divide
    // ------------------------------------------------------------------
    wire [15:0] alu_r;
    wire [5:0]  alu_f, alu_fm;

    alu u_alu (.op(aop), .bop(abop), .s(as_), .d(ad), .cnt(acnt),
               .r(alu_r), .f(alu_f), .fmask(alu_fm));

    wire jtaken;
    jcond u_jcond (.cc(ir[11:8]), .st(st[15:10]), .taken(jtaken));

    /* verilator lint_off UNUSEDSIGNAL */
    wire        md_busy;                // the core waits for md_done instead
    /* verilator lint_on UNUSEDSIGNAL */
    wire        md_done, md_wr;
    wire [15:0] md_rhi, md_rlo;
    wire [5:0]  md_f, md_fm;

    muldiv u_md (.clk(clk), .rst(rst), .start(md_start), .op(md_op), .src(md_src),
                 .dhi(md_hi), .dlo(md_lo), .busy(md_busy), .done(md_done),
                 .hi(md_rhi), .lo(md_rlo), .wr(md_wr), .f(md_f), .fmask(md_fm));

    // 990/12 floating point (fpu.v, spec §6.8). The multiple-precision
    // engine loads the operand into mba and the FPA (R0-R3, workspace
    // memory) into mbb, each left-aligned; the result goes back the same way.
    // Format 6 (X_FPS): ir[9] double, ir[8:6] AR CIR SR MR DR LR STR.
    // Format 7 (X_FPR): ir[0] double, ir[2:1] CRI NEGR CRE CER.
    reg          fp_start;
    wire         fp_f6  = (x12op == X_FPS);
    wire         fp_cr  = (x12op == X_CR);                  // 99115A CR: DA - SA, single
    wire         fp_dbl = fp_cr ? 1'b0 : fp_f6 ? ir[9] : ir[0];
    wire         fp_cir = fp_f6 && (ir[8:6] == 3'd2);       // CIR CID: a word operand
    wire         fp_str = fp_f6 && (ir[8:6] == 3'd7);       // STR STD
    reg  [3:0]   fp_op;                                     // fpu.v's OP_ codes
    always @(*) begin
        if (fp_cr)
            fp_op = 4'd1;                   // CR: SUB
        else if (fp_f6)
            case (ir[8:6])
                3'd1:    fp_op = 4'd0;      // AR AD
                3'd2:    fp_op = 4'd6;      // CIR CID
                3'd3:    fp_op = 4'd1;      // SR SD
                3'd4:    fp_op = 4'd2;      // MR MD
                3'd5:    fp_op = 4'd3;      // DR DD
                3'd6:    fp_op = 4'd8;      // LR LD
                default: fp_op = 4'd9;      // STR STD
            endcase
        else
            case (ir[2:1])
                2'd0:    fp_op = 4'd4;      // CRI CDI
                2'd1:    fp_op = 4'd7;      // NEGR NEGD
                2'd2:    fp_op = 4'd5;      // CRE CDE
                default: fp_op = 4'd6;      // CER CED: R0-R1
            endcase
    end
    wire [63:0]  fp_b = fp_cr  ? {mba[127:96], 32'h0} :
                        !fp_f6 ? {mbb[127:96], 32'h0} :
                        fp_cir ? {{16{mba[127]}}, mba[127:112], 32'h0} : mba[127:64];
    // The 99115A's AR SR MR DR CRI CRE: the 99110A ROM's arithmetic, bit
    // for bit (fpu.v with rom = 1, decisions 88, 90), and LR STR NEGR, whose status the
    // ROM takes from both words, and CR. Its C and OV replace the status's
    // (not for LR STR NEGR), and CRI writes R1 as well as R0.
    wire         fp_rom = x99_on && (fp_cr || (!fp_dbl &&
                          (fp_f6 ? (ir[8:6] != 3'd2) : (ir[2:1] != 2'd3))));
    wire [2:0]   fp_rop3 = fp_f6 ? ((ir[8:6] == 3'd6 || ir[8:6] == 3'd7) ? 3'd6 :
                                   {1'b0, ir[8:7] == 2'b10, ir[8:6] == 3'd3 || ir[8:6] == 3'd5})
                                : ir[1] ? 3'd7 : {2'b10, ir[2]};
                                // AR SR MR DR, LR STR; CRI CRE, NEGR
    wire [3:0]   fp_rop = fp_cr ? 4'd8 : {1'b0, fp_rop3};
    wire         fp_done, fp_lgt, fp_agt, fp_eq, fp_c, fp_ov;
    wire [63:0]  fp_r;
    generate
        if (ISA12 != 0 && FPU != 0) begin : g_fpu
            // ROM path: CR's source is a, its destination b; STR's b is the FPA
            wire [63:0] fa_in = fp_cr ? {mba[127:96], 32'h0} : mbb[127:64];
            wire [63:0] fb_in = fp_cr ? {mbb[127:96], 32'h0} :
                                (fp_rom && fp_str) ? {mbb[127:96], 32'h0} : fp_b;
            fpu u_fp (.clk(clk), .rst(rst), .start_i(fp_start), .op_i(fp_rom ? fp_rop : fp_op),
                      .rom_i(fp_rom), .dbl_i(fp_dbl), .a_i(fa_in), .b_i(fb_in), .done(fp_done), .r(fp_r),
                      .lgt(fp_lgt), .agt(fp_agt), .eq(fp_eq), .c(fp_c), .ov(fp_ov));
        end else begin : g_nofpu
            /* verilator lint_off UNUSEDSIGNAL */
            wire fp_unused = &{1'b0, fp_start, fp_op, fp_b, fp_rom, fp_rop};   // no floating point
            /* verilator lint_on UNUSEDSIGNAL */
            assign fp_done = 1'b0;
            assign fp_r    = 64'd0;
            assign {fp_lgt, fp_agt, fp_eq, fp_c, fp_ov} = 5'd0;
        end
    endgenerate

    // ------------------------------------------------------------------
    // Helpers
    // ------------------------------------------------------------------
    function [15:0] radr;               // address of register r (r may be 16)
        input [15:0] w;
        input [4:0]  r;
        begin
            radr = w + {10'b0, r, 1'b0};
        end
    endfunction

    // String engine operand kind and map: sel 0 source, 1 destination.
    function [3:0] s_kind;
        input sel;
        begin
            s_kind = (sel ? md_reg : ms_reg) ? K_WS : (sel ? K_DOP : K_SOP);
        end
    endfunction

    function [2:0] s_map;
        input sel;
        begin
            s_map = opmap(sel ? md_m2 : ms_m2, sel ? md_reg : ms_reg, sel ? md_mm : ms_mm);
        end
    endfunction

    // CRC: one byte into the partial sum, low bit first (sim990 crc()).
    function [15:0] crc8;
        input [15:0] c;
        input [7:0]  b;
        input [15:0] poly;
        integer k;
        reg [15:0] t;
        begin
            t = c ^ {b, 8'h00};
            for (k = 0; k < 8; k = k + 1)
                t = t[0] ? ((t >> 1) ^ poly) : (t >> 1);
            crc8 = t;
        end
    endfunction

    function [7:0] bsel;                // byte at an address from its word
        input [15:0] w;
        input        odd;
        begin
            bsel = odd ? w[7:0] : w[15:8];
        end
    endfunction

    function [15:0] bmerge;             // put byte b into word w at an address
        input [15:0] w;
        input [7:0]  b;
        input        odd;
        begin
            bmerge = odd ? {w[15:8], b} : {b, w[7:0]};
        end
    endfunction

    // Privileged CRU range: bit address >0E00 and up in each half (CRU
    // >1C00->7FFE serial, >9C00->FFFE parallel; spec §7.2).
    function cru_privaddr;
        input [13:0] a;                 // bit address without the half-select bit
        begin
            cru_privaddr = (a[13:0] >= 14'h0E00);
        end
    endfunction

    function [15:0] cnt_mask;           // low n bits set, n = 1..16
        input [4:0] n;
        begin
            cnt_mask = (n >= 5'd16) ? 16'hFFFF : ((16'h0001 << n) - 16'h0001);
        end
    endfunction

    // 990/12 opcodes handled so far (decision 66; spec §6.9).
    function [5:0] x12dec;
        input [15:0] i;
        begin
            casez (i)
                16'b0000_0000_0011_????: x12dec = X_STPC;
                16'b0000_0000_0111_????: x12dec = X_LIM;
                16'b0000_0000_1011_????: x12dec = X_BLSK;
                16'h002B:                x12dec = X_MOVA;
                16'h002E:                x12dec = X_EINT;
                16'h002F:                x12dec = X_DINT;
                16'h0C09:                x12dec = X_TMB;
                16'h0C0A:                x12dec = X_TCMB;
                16'h0C0B:                x12dec = X_TSMB;
                16'h0C0C:                x12dec = X_SRJ;
                16'h0C0D:                x12dec = X_ARJ;
                16'h0C08:                x12dec = X_NRM;
                16'h001C:                x12dec = X_SRAM;
                16'h001D:                x12dec = X_SLAM;
                16'h001E:                x12dec = X_RTO;
                16'h001F:                x12dec = X_LTO;
                16'h0020:                x12dec = X_CNTO;
                16'h0025:                x12dec = X_SWPM;
                16'h0026:                x12dec = X_XORM;
                16'h0027:                x12dec = X_ORM;
                16'h0028:                x12dec = X_ANDM;
                16'h0029:                x12dec = X_SM;
                16'h002A:                x12dec = X_AM;
                16'h0023:                x12dec = X_BDC;
                16'h0024:                x12dec = X_DBC;
                16'h0021:                x12dec = X_SLSL;
                16'h0022:                x12dec = X_SLSP;
                16'b0000_0011_1111_????: x12dec = X_EP;
                16'b0000_1110_0000_????: x12dec = X_IOF;
                16'b0000_1100_0001_????: x12dec = X_INSF;
                16'b0000_1100_0010_????: x12dec = X_XV;
                16'b0000_1100_0011_????: x12dec = X_XF;
                16'b0000_0000_0100_????: x12dec = X_CS;
                16'b0000_0000_0101_????: x12dec = X_SEQB;
                16'b0000_0000_0110_????: x12dec = X_MOVS;
                16'b0000_0000_1100_????: x12dec = X_MVSR;
                16'b0000_0000_1101_????: x12dec = X_MVSK;
                16'b0000_0000_1110_????: x12dec = X_POPS;
                16'b0000_0000_1111_????: x12dec = X_PSHS;
                16'b0000_1110_0001_????: x12dec = X_SNEB;
                16'b0000_1110_0010_????: x12dec = X_CRC;
                16'b0000_1110_0011_????: x12dec = X_TS;
                16'b0000_1100_0000_0???,                    // CRI..CED
                16'b0000_1100_0000_111?: x12dec = X_FPR;    // XIT
                16'b0000_11?1_????_????,                    // AR..STD: ir[8:6] != 0
                16'b0000_11?0_1???_????,
                16'b0000_11?0_01??_????: x12dec = X_FPS;
                default:                 x12dec = X_NONE;
            endcase
        end
    endfunction

    wire       setb   = !isa10;                  // set B (10A, /12): not on the 990/10
    // On the 99115A, x12dec covers its subset of the 990/12 set: mid99 has
    // already turned away every opcode it doesn't have.
    wire [5:0] x12_raw = (x99_on && ir == 16'h0301) ? X_CR :
                         (x99_on && ir == 16'h0302) ? X_MM :
                         (x12_on || x99_on) ? x12dec(ir) : X_NONE;
    // FPU = 0: the floating-point opcodes decode as illegal; XIT (format 7
    // with ir[3] set) does not use the FPU.
    wire       x12_fp  = (x12_raw == X_FPS) || (x12_raw == X_CR) ||
                         ((x12_raw == X_FPR) && !ir[3]);
    wire [5:0] x12_ir  = (FPU == 0 && x12_fp) ? X_NONE : x12_raw;

    // 99115A (spec §6.9): the opcodes that are MID on it, after the DM's
    // list (§10.5.18) less those the 99110A's Macrostore ROM supplies and the
    // 99115A has in hardware. With no Macrostore yet, a MID opcode sets
    // ILLOP and traps to level 2, as a 99000 with Macrostore off does (DM
    // §4.4.2).
    function mid99;
        input [15:0] o;
        begin
            if (o[15:12] != 4'h0 || o[11:10] == 2'b10)
                mid99 = 1'b0;                       // >1000 up; shifts >0800->0BFF
            else if (o[11:10] == 2'b01)             // >0400->07FF: format VI, LDS LDD
                mid99 = (o[9:7] == 3'b111) && !(o == 16'h0780 || o == 16'h07C0);
            else if (o[11:10] == 2'b11)             // >0C00->0FFF
                mid99 = !(o == 16'h0C00 || o == 16'h0C02 ||       // CRI NEGR
                          o == 16'h0C04 || o == 16'h0C06 ||       // CRE CER
                          (o >= 16'h0C09 && o <= 16'h0C0B) ||     // TMB TCMB TSMB
                          o == 16'h0C0E || o == 16'h0C0F ||       // XIT
                          (o >= 16'h0C40 && o <= 16'h0DFF));      // AR CIR SR MR DR LR STR
            else if (o[9:8] == 2'b11)               // >0300->03FF
                mid99 = !(o == 16'h0300 || o == 16'h0301 || o == 16'h0302 ||  // LIMI CR MM
                          o == 16'h0340 || o == 16'h0360 || o == 16'h0380 ||
                          o == 16'h03A0 || o == 16'h03C0 || o == 16'h03E0);
            else if (o[9:8] == 2'b10)               // >0200->02FF: bit 11 0; LWPI exact
                mid99 = o[4] || (o[7:5] == 3'b111 && o[3:0] != 4'h0);
            else                                    // >0000->01FF
                mid99 = !(o == 16'h001C || o == 16'h001D || o == 16'h0029 || o == 16'h002A ||
                          o[9:5] == 5'b00100 ||                    // LST LWP >0080->009F
                          o[9:4] == 6'b001011 ||                   // BLSK >00B0->00BF
                          o[9:6] >= 4'h5);                         // BIND DIVS MPYS
        end
    endfunction

    // Multiple-precision engine (core12.vh).
    wire [15:0]  mbase = msel ? mda : msa;
    wire [4:0]   mn    = msel ? mdn : msn;
    wire [15:0]  madr  = mbase + {11'b0, mi};
    wire         mreg  = msel ? md_reg : ms_reg;
    wire [3:0]   mkind = mreg ? K_WS : (msel ? K_DOP : K_SOP);
    wire [2:0]   mmap  = opmap(msel ? md_m2 : ms_m2, mreg, msel ? md_mm : ms_mm);

    // String engine (core12.vh). Step sj walks the string: forward it is
    // the byte offset (a tagged string's tag at offset 0); MVSR and PSHS
    // count data bytes from the end.
    wire         s_rev   = (x12op == X_MVSR) || (x12op == X_PSHS);
    wire         s_move  = (x12op == X_MOVS) || (x12op == X_MVSR) || (x12op == X_MVSK) ||
                           (x12op == X_POPS) || (x12op == X_PSHS);
    wire [15:0]  s_tot   = sn + {15'b0, stg};                       // bytes in the string
    wire [15:0]  s_off   = s_rev ? (s_tot - 16'd1 - sj) : sj;
    wire         s_first = s_rev ? (sj == sn - 16'd1) : (sj == {15'b0, stg});  // first data byte
    wire [7:0]   s_bin   = sadr[0] ? mdr[7:0] : mdr[15:8];          // byte read
    wire         s_intok = (s_tot >= 16'd16) && (sj != sj0);
    // Where a string or list search broken off by an interrupt starts again:
    // the LDS or LDD before it if it has one (so the prefix applies again,
    // as sim990 does), else the instruction itself.
    wire [15:0]  s_rpc   = (lds_cur || ldd_cur) ? ppc : ipc;
    wire [15:0]  s_tagn  = (s_bin == 8'h00) ? 16'd256 : {8'h00, s_bin};  // a tag's length
    // Compare to zero with one more byte b (MOVS etc., TS): ST bits 0-2
    // hold the running result, so it survives an interrupt. Negative is
    // L> without A> once a non-zero byte is seen.
    function [2:0] s_zst;
        input [7:0] b;
        input [2:0] z;                  // ST bits 0-2 so far
        input       first;              // b is the first data byte
        reg lgt, neg;
        begin
            lgt   = z[2] || (b != 8'h00);
            neg   = first ? b[7] : (z[2] && !z[1]);
            s_zst = {lgt, lgt && !neg, z[0] && (b == 8'h00)};
        end
    endfunction
    wire [2:0]   s_zb    = s_zst(s_bin, st[15:13], s_first);                            // ... with the byte read
    // stack limits: limit <= low end, no wrap, high end <= bottom
    wire [15:0]  s_end   = s_rev ? sn : s_tot;                      // last step + 1
    wire [15:0]  s_start = (sck0 == 16'hFFFF) ? (s_rev ? 16'd0 : {15'b0, stg}) : sck0 + 16'd1;
    wire         s_ksel  = (x12op == X_PSHS);                       // stack descriptor side
    wire [15:0]  s_kbase = {s_ksel ? mda[15:1] : msa[15:1], 1'b0};   // descriptor word
    wire [1:0]   s_kt    = s_ksel ? ir2[11:10] : ir2[5:4];
    wire [15:0]  s_incs  = (x12op == X_SLSL || x12op == X_SLSP) ? 16'd10 :
                           (x12op == X_SEQB || x12op == X_SNEB) ? 16'd2 :
                           (x12op == X_TS) ? 16'd256 :
                           (x12op == X_MVSK || x12op == X_POPS) ? 16'd6 : s_tot;
    wire [15:0]  s_incd  = (x12op == X_SLSL || x12op == X_SLSP) ? 16'd4 :
                           (x12op == X_CRC) ? 16'd2 : (x12op == X_PSHS) ? 16'd6 : s_tot;

    // List searches (SLSL, SLSP): the control block (link and compare
    // displacements, test value, mask, terminal link) and the node pair
    // (current in stos, previous in slim). sj counts the seven words read.
    reg          sovf;                     // the stack check, registered (S_SGP)
    reg  [15:1]  slk, scd;                  // displacements, LSB ignored
    reg  [15:0]  stv, stm, stt;
    wire [15:0]  sl_src  = {msa[15:1], 1'b0};
    wire [15:0]  sl_dst  = {mda[15:1], 1'b0};
    wire [15:0]  sl_wa   = (sj < 16'd4) ? sl_src + {sj[14:0] + 15'd1, 1'b0}         // next word to read
                                        : sl_dst + {sj[14:0] - 15'd4, 1'b0};
    wire [15:1]  sl_disp = (state == S_LS6) ? scd : slk;
    wire [15:1]  sl_la   = stos[15:1] + sl_disp;                             // SLSL: logical word address
    wire [20:1]  sl_pa   = {stos, 4'b0000} + {{5{sl_disp[15]}}, sl_disp};    // SLSP: bias * >20 + disp
    wire [15:0]  sl_a    = mdr & stm;
    wire [15:0]  sl_b    = stv & stm;
    reg          sl_hit;
    always @(*) begin
        case (ir2[15:12])
            4'd0:    sl_hit = (sl_a == sl_b);                       // EQ
            4'd1:    sl_hit = (sl_a != sl_b);                       // NE
            4'd2:    sl_hit = (sl_a >= sl_b);                       // HE
            4'd3:    sl_hit = (sl_a <  sl_b);                       // L
            4'd4:    sl_hit = ($signed(sl_a) >= $signed(sl_b));     // GE
            4'd5:    sl_hit = ($signed(sl_a) <  $signed(sl_b));     // LT
            4'd6:    sl_hit = (sl_a <= sl_b);                       // LE
            4'd7:    sl_hit = (sl_a >  sl_b);                       // H
            4'd8:    sl_hit = ($signed(sl_a) <= $signed(sl_b));     // LTE
            4'd9:    sl_hit = ($signed(sl_a) >  $signed(sl_b));     // GT
            default: sl_hit = 1'b0;                                 // reserved: refused before
        endcase
    end
    wire [7:0]   s_m     = s_bin & smb;                             // SEQB SNEB masked byte
    wire [15:0]  s_crcn  = crc8(scrc, s_bin, spoly);                // CRC with the byte read
    wire [16:0]  s_up    = {1'b0, stos} + {1'b0, s_tot};
    wire [16:0]  s_dn    = {1'b0, stos} - {1'b0, s_tot};
    wire         s_ovf   = (x12op == X_PSHS)
                           ? !(slim <= s_dn[15:0] && !s_dn[16] && stos <= sbot)
                           : !(slim <= stos && !s_up[16] && s_up[15:0] <= sbot);
    wire         mpair = !madr[0] && (mi + 5'd1 < mn);      // a whole word of the field
    wire [15:0]  mtop  = msel ? mbb[127:112] : mba[127:112];
    // The word step (S_MW, spec §17.36): one 16-bit word of AM (mbb + mba),
    // SM (mbb - mba; the carry out is C, no borrow), ANDM ORM XORM, SWPM's
    // comparison, or a negation (BDC: 0 - mba, DBC: 0 - mbb), from the
    // least significant word. Eight steps; mba and mbb rotate right by a
    // word each step, so the top word comes last and gives the signs.
    wire         m_ng   = (x12op == X_BDC) || (x12op == X_DBC);
    wire         m_inv  = m_ng || (x12op == X_SM);
    wire [15:0]  mw_a   = mba[15:0];
    wire [15:0]  mw_b   = mbb[15:0];
    wire [15:0]  mw_x   = m_ng ? 16'h0000 : mw_b;
    wire [15:0]  mw_y   = ((x12op == X_DBC) ? mw_b : mw_a) ^ {16{m_inv}};
    wire [16:0]  mw_s   = {1'b0, mw_x} + {1'b0, mw_y} + {16'd0, mcy};
    wire [15:0]  mw_r   = (x12op == X_ANDM) ? (mw_b & mw_a) :
                          (x12op == X_ORM)  ? (mw_b | mw_a) :
                          (x12op == X_XORM) ? (mw_b ^ mw_a) :
                          (x12op == X_SWPM) ? mw_b : mw_s[15:0];
    wire         mw_nz  = mnz || ((x12op == X_SWPM) ? (mw_a != mw_b) : (mw_r != 16'h0000));
    wire         mw_gt  = (mw_b > mw_a) || ((mw_b == mw_a) && mgt);
    wire         mw_gts = ({~mw_b[15], mw_b[14:0]} > {~mw_a[15], mw_a[14:0]}) || ((mw_b == mw_a) && mgt);
    // MM step: the high half plus the multiplicand if the multiplier's bit is 1
    wire [32:0]  mm_sum = {1'b0, mbb[127:96]} + (mbb[64] ? {1'b0, mba[127:96]} : 33'd0);
    wire [127:0] mlsb  = mmask & ~(mmask << 1);             // the source field's last bit
    // Field instructions: bit positions P (msc) to P+W-1 of the word, or of
    // the word pair when P+W > 16; mcnt walks the 32 bits from the left.
    wire [5:0]   mfend = {2'b0, msc} + {1'b0, mw};
    wire         mfin  = (mcnt[5:0] >= {2'b0, msc}) && (mcnt[5:0] < mfend);
    wire         mfld  = (x12op == X_IOF) || (x12op == X_INSF) || (x12op == X_XV) || (x12op == X_XF);

    // BDC double dabble: add 3 to each digit of 5 or more before a shift.

    // DBC: the accumulator times ten plus a digit.
    wire [7:0]   mdr_ch = madr[0] ? mdr[7:0] : mdr[15:8];
    wire [127:0] m_dec  = {mbb[124:0], 3'b000} + {mbb[126:0], 1'b0} + {124'd0, mdr_ch[3:0]};
    // bit 155 is never set: 2^128 - 1 has 39 digits, the first a 3
    /* verilator lint_off UNUSEDSIGNAL */
    // BDC, one digit per clock (spec §17.37): the low digit plus 3 if it is
    // 5 or more; its bits 2-0 and the carry from the digit below make the
    // digit that rotates in at the top, and its bit 3 carries to the next.
    wire [3:0]   mbd_lo  = mbcd[3:0];
    wire [3:0]   mbd_a3  = (mbd_lo >= 4'd5) ? mbd_lo + 4'd3 : mbd_lo;
    wire         mbd_cin = (mk == 6'd0) ? mba[127] : mcy;
    /* verilator lint_on UNUSEDSIGNAL */
    wire [15:0]  mbd_adr = mda + {11'b0, mi};               // BDC: the next character

    function [4:0] cnt16;               // count field, else from R0, 0 = 16
        input [3:0] f;
        input [3:0] r;
        begin
            cnt16 = (f != 4'd0) ? {1'b0, f} : (r != 4'd0) ? {1'b0, r} : 5'd16;
        end
    endfunction

    function [2:0] cmpz;                // {L>, A>, EQ} of a field against zero
        input [127:0] v;
        begin
            cmpz = {|v, (|v) & ~v[127], ~|v};
        end
    endfunction

    // Interrupts other than level 0 are blocked after DINT (990/12 only).
    wire ints_on = int_en || !isa12;

    // User-mode LST/RTWP: load ST0-ST5 and ST10, clear ST6 (spec §6.5),
    // keep ST7-ST9, ST11 and the mask.
    function [15:0] st_user_load;
        input [15:0] cur;
        input [15:0] val;
        begin
            st_user_load = (cur & 16'h01DF) | (val & 16'hFC20);
        end
    endfunction

    // Field-count of LDCR/STCR: 0 = 16; byte operand for 1-8 bits (Asm Ref).
    wire [4:0] crm_cnt  = (ir[9:6] == 4'd0) ? 5'd16 : {1'b0, ir[9:6]};
    wire       crm_byte = (crm_cnt <= 5'd8);

    // Last bit address of a CRU field.
    wire [13:0] cra_last = cra[13:0] + {9'b0, ccnt} - 14'd1;   // within the half

    // 99115A bit-parallel I/O (DM §5.4, §10.5.7): R12 bit 0 set makes LDCR
    // and STCR one transfer of a byte (CNT 1-8) or a word (CNT 0, 9-15);
    // CNT 3 and 11 then step R12 by 1 or 2. Decision 71: the map files are
    // the words at R12 = >9F80 + >10 * file + 2 * word (file 0-2, word 0-5
    // in L1 B1 L2 B2 L3 B3 order; spec §8.6), read and written by word
    // transfers in the core. Other parallel addresses go out on the CRU
    // port as one field of 8 or 16 bits.
    wire        pio     = x99_on && cra[14];
    // map-chip words: the 990 map files (>9F80-, spec §8.6), or with the
    // TIM99610 mapper the 16 page registers >9F80->9F9E (decision 81), the I
    // set >9FA0->9FBE and fault registers >9FC0->9FC2 (decision 83) and the
    // supervisor set >9FE0->9FFE (decision 85)
    wire        pio_map = pio && !crm_byte && cra[14:6] == 9'h13F &&
                          (p610 ? !cra[5] || cra[4] || cra[3:1] == 3'd0 :
                                  (!cra[5] && cra[4:3] != 2'd3 && cra[2:1] != 2'd3));
    wire        pio_inc = (ir[8:6] == 3'b011);                  // CNT 3 or 11
    // a privileged field: its first bit, or (serial) its last
    wire        crm_pv  = user && (cru_privaddr(cra[13:0]) || (!pio && cru_privaddr(cra_last)));
    reg  [15:0] r12v;                                           // R12 as read

    // 990/12 SRJ/ARJ results and the TMB bit mask (core12.vh).
    wire [15:0] rj_sub   = mdr - t1;
    wire [16:0] rj_add   = {1'b0, mdr} + {1'b0, t1};
    // EVAD: the field being evaluated and its user register's address
    wire [1:0]  ev_t  = ev_sel ? ir2[11:10] : ir2[5:4];
    wire [3:0]  ev_r  = ev_sel ? ir2[9:6] : ir2[3:0];
    wire [15:0] ev_ra = t1 + {11'b0, ev_r, 1'b0};
    wire [7:0]  tmb_mask = 8'h80 >> t1[2:0];

    // Destination value read in S_F1D (byte in bits 15:8).
    wire [15:0] dv = ea_byte ? {bsel(mdr, ea[0]), 8'h00} : mdr;

    // ------------------------------------------------------------------
    // State machine
    // ------------------------------------------------------------------

    task mem_call;
        input        we;
        input [15:0] a;
        input [15:0] wd;
        input [3:0]  kind;
        input [2:0]  mp;
        input        byt;
        input [7:0]  ret;
        begin
            m_req   <= !mp[2];
            ms_req  <= mp[2];
            ms_we   <= we;
            ms_a    <= a;
            ms_wd   <= wd;
            m_we    <= we;
            m_la    <= a;
            m_wdata <= wd;
            m_kind  <= kind;
            m_map   <= mp[1:0];
            m_ldx   <= !mp[2] && mp == ldmap &&
                       (kind == K_SOP || kind == K_SOPL || kind == K_DOP);
            m_byte  <= byt;
            mret    <= ret;
            state   <= S_MEM;
        end
    endtask

    task cru_call;
        input        we;
        input [14:0] a;
        input [4:0]  n;
        input [15:0] wd;
        input [7:0]  ret;
        begin
            c_req   <= 1'b1;
            c_we    <= we;
            if (we) f_cw <= 1'b1;
            c_addr  <= a;
            c_cnt   <= n;
            c_wdata <= wd & cnt_mask(n);
            mret    <= ret;
            state   <= S_CRU;
        end
    endtask

    task ea_start;
        input [1:0] t;
        input [3:0] r;
        input       byt;
        input       m2;
        input [7:0] ret;
        begin
            ea_t    <= t;
            ea_r    <= r;
            ea_byte <= byt;
            ea_m2   <= m2;
            ea_ret  <= ret;
            ea_ai   <= byt ? 16'd1 : 16'd2;
            state   <= S_EA;
        end
    endtask

    // The same with an autoincrement of n (990/12 fields and strings).
    task ea_startn;
        input [1:0]  t;
        input [3:0]  r;
        input [15:0] n;
        input        m2;
        input [7:0]  ret;
        begin
            ea_t    <= t;
            ea_r    <= r;
            ea_byte <= 1'b1;
            ea_m2   <= m2;
            ea_ret  <= ret;
            ea_ai   <= n;
            state   <= S_EA;
        end
    endtask

    // Read the operand at ea (word containing it).
    task op_read;
        input [3:0] kind;
        input [7:0] ret;
        begin
            mem_call(1'b0, {ea[15:1], 1'b0}, 16'h0000, ea_reg ? K_WS : kind,
                     opmap(ea_m2, ea_reg, ea_mm), ea_byte, ret);
        end
    endtask

    // Write the operand at ea.
    task op_write;
        input [15:0] d;
        input [3:0]  kind;
        input [7:0]  ret;
        begin
            mem_call(1'b1, {ea[15:1], 1'b0}, d, ea_reg ? K_WS : kind,
                     opmap(ea_m2, ea_reg, ea_mm), ea_byte, ret);
        end
    endtask

    task reg_read;
        input [4:0] r;
        input [7:0] ret;
        begin
            mem_call(1'b0, radr(wp, r), 16'h0000, K_WS, curmap, 1'b0, ret);
        end
    endtask

    task reg_write;
        input [4:0]  r;
        input [15:0] d;
        input [7:0]  ret;
        begin
            mem_call(1'b1, radr(wp, r), d, K_WS, curmap, 1'b0, ret);
        end
    endtask

    task alu_go;
        input [4:0]  op;
        input        bop;
        input [15:0] s;
        input [15:0] d;
        input [3:0]  n;
        input        w;
        input [3:0]  wk;
        begin
            aop   <= op;
            abop  <= bop;
            as_   <= s;
            ad    <= d;
            acnt  <= n;
            wb    <= w;
            wkind <= wk;
            state <= S_ALU;
        end
    endtask

    // Load a field into mba (sel 0) or mbb (sel 1), then go to ret.
    task m_load;
        input       sel;
        input [7:0] ret;
        begin
            msel  <= sel;
            mi    <= 5'd0;
            mnext <= ret;
            state <= S_MLD;
        end
    endtask

    // Store mba (sel 0, at msa) or mbb (sel 1, at mda), then go to ret.
    task m_store;
        input       sel;
        input [7:0] ret;
        begin
            msel  <= sel;
            mi    <= 5'd0;
            mnext <= ret;
            state <= S_MST;
        end
    endtask

    // String engine byte access: read the word holding a byte (the byte
    // is s_bin in the return state), or read-modify-write one byte.
    task s_rd;
        input        sel;
        input [15:0] a;
        input [7:0]  ret;
        begin
            ssel <= sel;
            sadr <= a;
            mem_call(1'b0, {a[15:1], 1'b0}, 16'h0000, s_kind(sel), s_map(sel), 1'b1, ret);
        end
    endtask

    task s_wr;
        input        sel;
        input [15:0] a;
        input [7:0]  b;
        input [7:0]  ret;
        begin
            sbyte <= b;
            sret  <= ret;
            s_rd(sel, a, S_SBW);
        end
    endtask

    // A MID opcode (spec §6.10): with MID mode 1, enter Macrostore through
    // entry-table word idx; inside Macrostore, leave as >0382 does (Claude's
    // choice: the DM does not say); otherwise ILLOP and level 2 (§6.9).
    task mid_go;
        input [3:0]  idx;
        input [15:0] op;
        input [12:0] r3;
        begin
            if (ms) begin
                msx <= 2'd2;
                reg_read(5'd15, S_RT1);
            end else if (ms_on) begin
                msi   <= idx;
                msop  <= op;
                msr3  <= r3;
                state <= S_MSE0;
            end else begin
                f_ill <= 1'b1;
                state <= S_END;
            end
        end
    endtask

    task cs_start;
        input [1:0]  typ;
        input [15:0] vec;
        input [3:0]  kind;
        input [2:0]  mp;
        input [3:0]  mask;
        begin
            cs_type <= typ;
            cs_vec  <= vec;
            cs_kind <= kind;
            cs_map  <= mp;
            cs_mask <= mask;
            state   <= S_CS0;
        end
    endtask

    task ld_start;                      // load six words into a map file
        input [15:0] base;
        input [1:0]  file;
        input        m2;
        input [3:0]  kind;
        begin
            ld_base <= base;
            ld_file <= file;
            ld_m2   <= m2;
            ld_kind <= kind;
            ld_i    <= 3'd0;
            state   <= S_LD;
        end
    endtask

    // Interrupt selection at an instruction boundary. The controller's
    // request is registered here (Claude's design, for 100 MHz): a new
    // request is seen one clock later, which software cannot tell
    // (decision 47). The mask (st) and the error register's request stay
    // live, so a mask lowered by LIMI or RTWP takes effect at once and the
    // S_ERRW wait still suffices.
    reg  [3:0] irq_lvl_r;
    reg        irq_pend_r;
    always @(posedge clk) begin
        irq_lvl_r  <= rst ? 4'd0 : irq_lvl;
        irq_pend_r <= !rst && irq_pend;
    end
    wire [3:0] lvl_sel  = (err_irq && (!irq_pend_r || irq_lvl_r >= 4'd2)) ? 4'd2 : irq_lvl_r;
    wire       lvl_any  = err_irq || irq_pend_r;
    wire       lvl_take = lvl_any && (lvl_sel <= st[3:0]) && (lvl_sel != 4'd0);
    wire       from_ic  = irq_pend_r && (lvl_sel == irq_lvl_r) && !(err_irq && irq_lvl_r == 4'd2);
    // S_BOUND would take an interrupt (990/12 strings stop at a byte for it)
    wire       irq_now  = !inh && !ms && (nmi_pend || lrex_nmi || (ints_on && lvl_take));
    // Macrostore SBO/SBZ: an interrupt is pending (DM §7.3.3.6)
    wire       ms_ipend = nmi_pend || lrex_nmi || (ints_on && lvl_take);

    always @(posedge clk) begin
        // one-cycle pulses
        irq_ack    <= 1'b0;
        nmi_ack    <= 1'b0;
        restart    <= 1'b0;
        err_privop <= 1'b0;
        err_illop  <= 1'b0;
        err_map    <= 1'b0;
        err_af     <= 1'b0;
        err_so     <= 1'b0;
        ml_we      <= 1'b0;
        ml_commit  <= 1'b0;
        ml_dw      <= 1'b0;
        md_start   <= 1'b0;
        fp_start   <= 1'b0;
        ms_req     <= 1'b0;

        if (rst) begin
            state   <= S_RESET;
            m_req   <= 1'b0; m_we <= 1'b0; m_byte <= 1'b0; m_la <= 16'h0000;
            m_wdata <= 16'h0000; m_kind <= K_IAQ; m_map <= 2'd0; m_ph <= 5'd0; m_ldx <= 1'b0;
            ms_we   <= 1'b0; ms_a <= 16'h0000; ms_wd <= 16'h0000;
            ms <= 1'b0; msx <= 2'd0; msi <= 4'd0; msop <= 16'h0000; msr3 <= 13'd0;
            ldf <= 3'b111; ld_first <= 16'h0000; ev7ws <= 1'b0; ev8ws <= 1'b0;
            iwp <= 16'h0000; ist <= 16'h0000; ul_a <= 64'd0; ul_v <= 64'd0; ul_n <= 3'd0; undo <= 1'b0; itrap <= 1'b1;
            ev_sel <= 1'b0; ev_v <= 16'h0000; ev_x <= 16'h0000; ev_sa <= 16'h0000;
            ev_sra <= 16'h0000; ea_mm <= 1'b1; ms_mm <= 1'b1; md_mm <= 1'b1;
            c_req   <= 1'b0; c_we <= 1'b0; c_addr <= 15'h0000; c_cnt <= 5'd0;
            c_wdata <= 16'h0000;
            irq_ack_lvl <= 4'd0;
            ml_idx  <= 3'd0; ml_data <= 16'h0000; ml_file <= 2'd0; ml_hi <= 1'b0; r12v <= 16'h0000;
            pc <= 16'h0000; wp <= 16'h0000; st <= 16'h0000; ir <= 16'h0000;
            ipc <= 16'h0000; ppc <= 16'h0000; mdr <= 16'h0000; cdr <= 16'h0000; cls <= CL_ILL;
            mret <= S_RESET; ea_ret <= S_RESET;
            ea_t <= 2'd0; ea_r <= 4'd0; ea_byte <= 1'b0; ea_m2 <= 1'b0; ea_reg <= 1'b0;
            ea_ai <= 16'd2;
            ea <= 16'h0000; sv <= 16'h0000; dw <= 16'h0000; t1 <= 16'h0000; t2 <= 16'h0000;
            aop <= ALU_MOV; abop <= 1'b0; as_ <= 16'h0000; ad <= 16'h0000; acnt <= 4'd0;
            wb <= WB_NONE; wkind <= K_SOP;
            md_op <= MD_MPY; md_src <= 16'h0000; md_hi <= 16'h0000; md_lo <= 16'h0000;
            md_r <= 4'd0;
            cra <= 15'h0000; ccnt <= 5'd0;
            cs_type <= CS_RESET; cs_vec <= 16'h0000; cs_kind <= K_INTA; cs_map <= 3'd0;
            cs_mask <= 4'd0; owp <= 16'h0000; opc <= 16'h0000; ost <= 16'h0000;
            ld_base <= 16'h0000; ld_i <= 3'd0; ld_file <= 2'd0; ld_m2 <= 1'b0;
            ld_kind <= K_SOP;
            lds_cur <= 1'b0; ldd_cur <= 1'b0; lds_nxt <= 1'b0; ldd_nxt <= 1'b0;
            inh <= 1'b0; idling <= 1'b0; lrex_nmi <= 1'b0; illop_trap <= 1'b0;
            f_priv <= 1'b0; f_ill <= 1'b0; f_af <= 1'b0; abort <= 1'b0;
            x12op <= X_NONE; ir2 <= 16'h0000; int_en <= 1'b1;
            mba <= 128'd0; mbb <= 128'd0; mmask <= 128'd0; msa <= 16'h0000; mda <= 16'h0000;
            ms_reg <= 1'b0; ms_m2 <= 1'b0; md_reg <= 1'b0; md_m2 <= 1'b0;
            msn <= 5'd1; mdn <= 5'd1; msc <= 4'd0; mi <= 5'd0; msel <= 1'b0;
            mnext <= S_END; mcnt <= 8'd0; mval <= 8'd0; mfound <= 1'b0;
            mcy <= 1'b0; mnz <= 1'b0; mgt <= 1'b0;
            mw <= 5'd1; mfs <= 16'h0000; mbcd <= 156'd0; mk <= 6'd0;
            sn <= 16'h0000; stg <= 1'b0; sck0 <= 16'hFFFF; sj <= 16'h0000; sj0 <= 16'h0000;
            ssa <= 16'h0000; sda <= 16'h0000; stos <= 16'h0000; slim <= 16'h0000;
            sbot <= 16'h0000; sadr <= 16'h0000; ssel <= 1'b0; sret <= S_END;
            sbyte <= 8'h00; smb <= 8'h00; sdb <= 8'h00; slast <= 8'h00; stag <= 8'h00;
            sb <= 8'h00; scrc <= 16'h0000; spoly <= 16'h0000; sck_out <= 16'hFFFF;
            sbchk <= 1'b0; sno_inc <= 2'b00; f_so <= 1'b0; f_cw <= 1'b0;
            slk <= 15'd0; scd <= 15'd0; sovf <= 1'b0; stv <= 16'h0000; stm <= 16'h0000; stt <= 16'h0000;
        end else begin
            case (state)

            // ---------------- reset: LOAD through >FFFC (§5.3) ----------------
            S_RESET: begin
                st <= 16'h0000;
                itrap <= 1'b1;
                cs_start(CS_RESET, 16'hFFFC, K_INTA, 3'd0, 4'd0);
            end

            // ---------------- instruction boundary (§6.4) ----------------
            S_BOUND: begin
                itrap <= 1'b1;
                if (!inh && !ms && (nmi_pend || lrex_nmi)) begin
                    idling <= 1'b0;
                    restart <= 1'b1;
                    if (lrex_nmi) lrex_nmi <= 1'b0;
                    else          nmi_ack  <= 1'b1;
                    cs_start(CS_TRAP, 16'hFFFC, K_INTA, 3'd0, 4'd0);
                end else if (!inh && !ms && ints_on && illop_trap) begin
                    // Illegal opcode: level 2 regardless of the mask (§6.3).
                    idling     <= 1'b0;
                    illop_trap <= 1'b0;
                    cs_start(CS_TRAP, 16'h0008, K_INTA, 3'd0, 4'd1);
                end else if (!inh && !ms && ints_on && lvl_take) begin
                    idling <= 1'b0;
                    if (from_ic) begin
                        irq_ack     <= 1'b1;
                        irq_ack_lvl <= lvl_sel;
                    end
                    cs_start(CS_TRAP, {10'b0, lvl_sel, 2'b00}, K_INTA, 3'd0, lvl_sel - 4'd1);
                end else if (idling) begin
                    state <= S_BOUND;               // IDLE: wait for an interrupt
                end else begin
                    inh <= 1'b0;
                    ipc <= pc;
                    ppc <= ipc;
                    itrap <= 1'b0;
                    if (!lds_cur && !ldd_cur) begin     // a new restart point
                        iwp  <= wp;
                        ist  <= st;
                        ul_n <= 3'd0;
                    end
                    mem_call(1'b0, pc, 16'h0000, K_IAQ, curmap, 1'b0, S_IF);
                    pc  <= pc + 16'd2;
                end
            end

            S_IF: begin
                ir    <= mdr;
                state <= S_DECODE;
            end

            // ---------------- memory and CRU calls ----------------
            S_MEM: if (m_ack || ms_ack) begin
                m_req <= 1'b0;
                mdr   <= ms_ack ? ms_rdata : m_rdata;
                if (!ms_ack && (m_err || m_tlto) && !undo) begin
                    // Mapping error (§8.4) or no memory (§9): abandon the
                    // instruction; no later writes. memsys flags the TILINE
                    // timeout in the error register itself.
                    if (m_err) err_map <= 1'b1;
                    if (x99_on && rf_on && m_err && !ms && !itrap) begin
                        // Restartable (decision 85): back to the start of
                        // the instruction or its LDS/LDD prefix, with WP,
                        // ST and the autoincrements as they were there
                        pc      <= (lds_cur || ldd_cur) ? ld_first : ipc;
                        wp      <= iwp;
                        st      <= ist;
                        lds_nxt <= 1'b0;
                        ldd_nxt <= 1'b0;
                        lds_cur <= 1'b0;
                        ldd_cur <= 1'b0;
                        undo    <= 1'b1;
                        state   <= S_UNDO;
                    end else begin
                        abort <= 1'b1;
                        state <= S_END;
                    end
                end else
                    state <= mret;
            end

            S_CRU: if (c_ack) begin
                c_req <= 1'b0;
                cdr   <= c_rdata & cnt_mask(c_cnt);
                state <= mret;
            end

            // ---------------- operand address evaluation ----------------
            S_EA: begin
                // Macrostore: the base register decides main memory or
                // Macrostore, and its bus code (SOP R6 R8, DOP R7 R12) the
                // long-distance flag (DM §7.3.3.4, Tables 9 and 10)
                if (ms) begin
                    ea_mm <= (ea_t != 2'd0) && !(ea_t == 2'd2 && ea_r == 4'd0) && MS_MMREG[ea_bi];
                    ea_m2 <= (lds_cur && (ea_bi == 4'd6 || (ea_bi == 4'd8 && !ev8ws))) ||
                             (ldd_cur && ((ea_bi == 4'd7 && !ev7ws) || ea_bi == 4'd12));
                end else
                    ea_mm <= 1'b1;
                case (ea_t)
                    2'd0: begin
                        ea     <= radr(wp, {1'b0, ea_r});
                        ea_reg <= 1'b1;
                        state  <= ea_ret;
                    end
                    2'd1: begin
                        ea_reg <= 1'b0;
                        reg_read({1'b0, ea_r}, S_EA1);
                    end
                    2'd2: begin
                        ea_reg <= 1'b0;
                        mem_call(1'b0, pc, 16'h0000, K_IOP, curmap, 1'b0, S_EA2);
                        pc <= pc + 16'd2;
                    end
                    default: begin
                        ea_reg <= 1'b0;
                        reg_read({1'b0, ea_r}, S_EA3);
                    end
                endcase
            end
            S_EA1: begin
                ea    <= mdr;
                state <= ea_ret;
            end
            S_EA2: begin
                if (ea_r == 4'd0) begin
                    ea    <= mdr;
                    state <= ea_ret;
                end else begin
                    t1 <= mdr;
                    reg_read({1'b0, ea_r}, S_EA2B);
                end
            end
            S_EA2B: begin
                ea    <= t1 + mdr;
                state <= ea_ret;
            end
            S_EA3: begin
                // autoincrement written back before the operand is read (sim990)
                ea <= mdr;
                if (x99_on && !ms && !ul_n[2]) begin    // logged for a restart
                    ul_a[{ul_n[1:0], 4'd0} +: 16] <= radr(wp, {1'b0, ea_r});
                    ul_v[{ul_n[1:0], 4'd0} +: 16] <= mdr;
                    ul_n <= ul_n + 3'd1;
                end
                reg_write({1'b0, ea_r}, mdr + ea_ai, S_EA3B);
            end
            S_EA3B: state <= ea_ret;

            // ---------------- decode ----------------
            S_DECODE: begin
                f_priv <= 1'b0;
                f_ill  <= 1'b0;
                f_af   <= 1'b0;
                abort  <= 1'b0;
                if (ms && (ir == 16'h0380 || ir == 16'h0381 || ir == 16'h0382 || ir == 16'h0384)) begin
                    // RTWP forms in Macrostore (DM §7.3.2): >0381 stays
                    cls <= CL_CTL;
                    msx <= (ir == 16'h0381) ? 2'd0 : (ir == 16'h0382) ? 2'd2 :
                           (ir == 16'h0384) ? 2'd3 : 2'd1;
                    reg_read(5'd15, S_RT1);
                end else if (ms && ir[15:6] == 10'b0000000100) begin
                    cls <= CL_CTL;                  // EVAD (DM §7.3.3.5), core12.vh
                    ea_start(ir[5:4], ir[3:0], 1'b0, 1'b0, S_EV0);
                end else if (x99_on && mid99(ir)) begin
                    cls <= CL_ILL;                  // 99115A: MID (§6.9, §6.10)
                    mid_go({1'b0, ir[10:8]}, ir, 13'd0);
                end else if (ir[15:14] != 2'b00) begin
                    // Format I
                    cls <= CL_F1;
                    ea_start(ir[5:4], ir[3:0], ir[12], lds_cur, S_F1S);
                end else if (ir[15:12] == 4'h2 || ir[15:12] == 4'h3) begin
                    case (ir[12:10])
                        3'd0, 3'd1, 3'd2: begin             // COC CZC XOR
                            cls <= CL_F3;
                            ea_start(ir[5:4], ir[3:0], 1'b0, lds_cur, S_F1S);
                        end
                        3'd3: begin                         // XOP
                            if (st[4]) begin                // ST11: a MID (§6.3, §6.10)
                                cls <= CL_ILL;
                                mid_go(4'd9, ir, 13'd0);
                            end else begin
                                cls <= CL_XOP;
                                ea_start(ir[5:4], ir[3:0], 1'b0, lds_cur, S_F6A);
                            end
                        end
                        3'd4: begin                         // LDCR
                            cls <= CL_LDCR;
                            ea_start(ir[5:4], ir[3:0], crm_byte, lds_cur, S_CRM1);
                        end
                        3'd5: begin                         // STCR
                            cls <= CL_STCR;
                            ea_start(ir[5:4], ir[3:0], crm_byte, lds_cur, S_CRM1);
                        end
                        3'd6: begin                         // MPY
                            cls <= CL_MPY;
                            ea_start(ir[5:4], ir[3:0], 1'b0, lds_cur, S_F1S);
                        end
                        default: begin                      // DIV
                            cls <= CL_DIV;
                            ea_start(ir[5:4], ir[3:0], 1'b0, lds_cur, S_F1S);
                        end
                    endcase
                end else if (ir[15:12] == 4'h1) begin
                    if (ir[11:8] <= 4'hC) begin             // jumps
                        cls <= CL_JMP;
                        if (jtaken)
                            pc <= pc + {{7{ir[7]}}, ir[7:0], 1'b0};
                        state <= S_END;
                    end else if (ms) begin                  // Macrostore (DM §7.3.3.6)
                        // SBO: jump if an interrupt is pending; SBZ: jump if
                        // EQ is 0 and none is; TB: no operation (undefined)
                        cls <= CL_JMP;
                        if ((ir[11:8] == 4'hD && ms_ipend) ||
                            (ir[11:8] == 4'hE && !st[13] && !ms_ipend))
                            pc <= pc + {{7{ir[7]}}, ir[7:0], 1'b0};
                        state <= S_END;
                    end else begin                          // SBO SBZ TB
                        cls <= CL_CRUB;
                        reg_read(5'd12, S_CRB1);
                    end
                end else if (ir[15:10] == 6'b000010) begin  // shifts
                    cls <= CL_SHIFT;
                    if (ir[7:4] == 4'd0)
                        reg_read(5'd0, S_SH1);
                    else begin
                        acnt <= ir[7:4];
                        reg_read({1'b0, ir[3:0]}, S_SH2);
                    end
                end else if (x99_on && ir[15:7] == 9'b000001111) begin
                    // 99115A LDS >0780, LDD >07C0 (DM B.3): no operand; the next
                    // instruction's source or destination goes through the
                    // other map; privileged; no interrupt before it is done.
                    cls <= CL_F6;
                    if (user)
                        f_priv <= 1'b1;
                    else begin
                        // a flag still active carries on: LDD then LDS (or
                        // LDS then LDD) make both operands long distance
                        ldd_nxt <= ir[6] || ldd_cur;
                        lds_nxt <= !ir[6] || lds_cur;
                        // R3 bits 0-2 for Macrostore, and R2 (DM §8.3, B.3)
                        if (!lds_cur && !ldd_cur) begin
                            ld_first <= ipc;
                            ldf      <= ir[6] ? 3'b011 : 3'b110;
                        end else if (ir[6])         // LDD after LDS: 000
                            ldf <= (ldf == 3'b110 || ldf == 3'b100) ? 3'b000 : ldf;
                        else                        // LDS after LDS 100, after LDD 010
                            ldf <= (ldf == 3'b110) ? 3'b100 : (ldf == 3'b011) ? 3'b010 : ldf;
                        inh <= 1'b1;
                    end
                    state <= S_END;
                end else if (ir[15:10] == 6'b000001) begin  // Format VI
                    cls <= CL_F6;
                    ea_start(ir[5:4], ir[3:0], 1'b0,
                             lds_cur && ir[9:6] != F6_BLWP && ir[9:6] != F6_B && ir[9:6] != F6_BL,
                             S_F6A);
                end else if (setb && ir[15:6] == 10'b0000000101) begin   // BIND
                    cls <= CL_BIND;
                    ea_start(ir[5:4], ir[3:0], 1'b0, lds_cur, S_F6A);
                end else if (setb && ir[15:6] == 10'b0000000110) begin   // DIVS
                    cls <= CL_DIVS;
                    ea_start(ir[5:4], ir[3:0], 1'b0, lds_cur, S_F1S);
                end else if (setb && ir[15:6] == 10'b0000000111) begin   // MPYS
                    cls <= CL_MPYS;
                    ea_start(ir[5:4], ir[3:0], 1'b0, lds_cur, S_F1S);
                end else if (ir[15:8] == 8'h02) begin       // Format VIII (bit 4 ignored, sim990)
                    cls <= CL_F8;
                    case (ir[7:5])
                        F8_STWP: reg_write({1'b0, ir[3:0]}, wp, S_END);
                        F8_STST: reg_write({1'b0, ir[3:0]}, st, S_END);
                        default: begin
                            mem_call(1'b0, pc, 16'h0000, K_IOP, curmap, 1'b0, S_IM1);
                            pc <= pc + 16'd2;
                        end
                    endcase
                end else if (ir == 16'h0300) begin          // LIMI
                    cls <= CL_LIMI;
                    mem_call(1'b0, pc, 16'h0000, K_IOP, curmap, 1'b0, S_IM1);
                    pc <= pc + 16'd2;
                end else if (ir[15:5] == 11'b00000011001) begin  // LMF >0320->033F
                    cls <= CL_LMF;
                    if (user) begin
                        f_priv <= 1'b1;
                        state  <= S_END;
                    end else
                        reg_read({1'b0, ir[3:0]}, S_LMF1);
                end else if (ir[15:8] == 8'h03 && ir[7:5] >= 3'd2 && ir[7:4] != 4'hF &&
                             !(x12_on && ir[4:0] != 5'd0)) begin
                    // IDLE RSET RTWP CKON CKOF LREX (>0340->03EF; the 990/12
                    // personality takes only the exact codes, spec §6.7)
                    cls <= CL_CTL;
                    if (ir[7:5] == 3'd4)                    // RTWP
                        reg_read(5'd15, S_RT1);
                    else if (user) begin
                        f_priv <= 1'b1;
                        state  <= S_END;
                    end else begin
                        case (ir[7:5])
                            3'd2:    cru_call(1'b1, XI_IDLE, 5'd1, 16'h0000, S_CTL2);
                            3'd3:    cru_call(1'b1, XI_RSET, 5'd1, 16'h0000, S_CTL2);
                            3'd5:    cru_call(1'b1, XI_CKON, 5'd1, 16'h0000, S_CTL2);
                            3'd6:    cru_call(1'b1, XI_CKOF, 5'd1, 16'h0000, S_CTL2);
                            default: cru_call(1'b1, XI_LREX, 5'd1, 16'h0000, S_CTL2);
                        endcase
                    end
                end else if (setb && ir[15:4] == 12'h008) begin     // LST
                    cls <= CL_LST;
                    reg_read({1'b0, ir[3:0]}, S_LST1);
                end else if (setb && ir[15:4] == 12'h009) begin     // LWP
                    cls <= CL_LWP;
                    reg_read({1'b0, ir[3:0]}, S_LWP1);
                end else if (x12_ir != X_NONE) begin        // 990/12 (core12.vh)
                    cls   <= CL_X12;
                    x12op <= x12_ir;
                    case (x12_ir)
                        X_STPC: reg_write({1'b0, ir[3:0]}, ipc, S_END);
                        X_LIM, X_EINT, X_DINT: begin        // privileged
                            if (user) begin
                                f_priv <= 1'b1;
                                state  <= S_END;
                            end else if (x12_ir == X_LIM)
                                reg_read({1'b0, ir[3:0]}, S_LIM1);
                            else begin
                                int_en <= (x12_ir == X_EINT);
                                if (x12_ir == X_EINT)
                                    inh <= 1'b1;            // effective after the next instruction
                                state  <= S_END;
                            end
                        end
                        X_FPS:                              // floating point: the operand
                            ea_startn(ir[5:4], ir[3:0],
                                      (ir[8:6] == 3'd2) ? 16'd2 : ir[9] ? 16'd8 : 16'd4,
                                      lds_cur, S_FP1);
                        X_FPR: begin                        // floating point: the FPA only
                            if (ir[3])
                                state <= S_END;             // XIT: no operation
                            else begin
                                mda    <= wp;
                                md_reg <= 1'b1;
                                md_m2  <= 1'b0;
                                mdn    <= ir[0] ? 5'd8 : 5'd4;
                                m_load(1'b1, S_FP3);
                            end
                        end
                        default: begin                      // second word
                            mem_call(1'b0, pc, 16'h0000, K_IOP, curmap, 1'b0, S_XW);
                            pc <= pc + 16'd2;
                        end
                    endcase
                end else begin
                    cls   <= CL_ILL;
                    f_ill <= 1'b1;
                    state <= S_END;
                end
            end

            // ---------------- two-operand path (F1, F3, MPY, DIV, MPYS, DIVS) ----------------
            S_F1S: op_read(K_SOP, S_F1SV);
            S_F1SV: begin
                sv <= ea_byte ? {bsel(mdr, ea[0]), 8'h00} : mdr;
                case (cls)
                    CL_F1:   ea_start(ir[11:10], ir[9:6], ir[12], ldd_cur, S_F1D);
                    CL_F3:   ea_start(2'd0, ir[9:6], 1'b0, 1'b0, S_F1D);
                    default: begin                          // MPY DIV MPYS DIVS
                        md_src <= mdr;
                        md_r   <= (cls == CL_MPY || cls == CL_DIV) ? ir[9:6] : 4'd0;
                        md_op  <= (cls == CL_MPY) ? MD_MPY : (cls == CL_DIV) ? MD_DIV :
                                  (cls == CL_MPYS) ? MD_MPYS : MD_DIVS;
                        state  <= S_MDS;
                    end
                endcase
            end
            S_F1D: begin
                if (cls == CL_F1 && ir[15:13] == 3'b110 && !ir[12])
                    state <= S_F1DV;                        // MOV: destination not read (sim990)
                else
                    op_read(K_DOP, S_F1DV);
            end
            S_F1DV: begin
                dw <= mdr;
                if (cls == CL_F1) begin
                    case (ir[15:13])
                        3'b010:  alu_go(ALU_SZC, ir[12], sv, dv, 4'd0, WB_EA,   K_DOP);
                        3'b011:  alu_go(ALU_SUB, ir[12], sv, dv, 4'd0, WB_EA,   K_DOP);
                        3'b100:  alu_go(ALU_CMP, ir[12], sv, dv, 4'd0, WB_NONE, K_DOP);
                        3'b101:  alu_go(ALU_ADD, ir[12], sv, dv, 4'd0, WB_EA,   K_DOP);
                        3'b110:  alu_go(ALU_MOV, ir[12], sv, dv, 4'd0, WB_EA,   K_DOP);
                        default: alu_go(ALU_SOC, ir[12], sv, dv, 4'd0, WB_EA,   K_DOP);
                    endcase
                end else begin
                    case (ir[12:10])
                        3'd0:    alu_go(ALU_COC, 1'b0, sv, dv, 4'd0, WB_NONE, K_WS);
                        3'd1:    alu_go(ALU_CZC, 1'b0, sv, dv, 4'd0, WB_NONE, K_WS);
                        default: alu_go(ALU_XOR, 1'b0, sv, dv, 4'd0, WB_EA,   K_WS);
                    endcase
                end
            end

            // ---------------- ALU and write-back ----------------
            S_ALU: begin
                st[15:10] <= (st[15:10] & ~alu_fm) | (alu_f & alu_fm);
                // Arithmetic fault: OV from add/subtract with ST10 set (sim990).
                if ((aop == ALU_ADD || aop == ALU_SUB) && alu_f[1] && st[5])
                    f_af <= !ms;                    // not in Macrostore (DM §7.3.3.1)
                if (wb == WB_EA)
                    op_write(abop ? bmerge(dw, alu_r[15:8], ea[0]) : alu_r, wkind, S_END);
                else
                    state <= S_END;
            end

            // ---------------- multiply / divide ----------------
            S_MDS: reg_read({1'b0, md_r}, S_MD1);
            S_MD1: begin
                md_hi <= mdr;
                if (md_op == MD_DIV || md_op == MD_DIVS)
                    reg_read({1'b0, md_r} + 5'd1, S_MD2);
                else begin
                    md_start <= 1'b1;
                    state    <= S_MDW;
                end
            end
            S_MD2: begin
                md_lo    <= mdr;
                md_start <= 1'b1;
                state    <= S_MDW;
            end
            S_MDW: if (md_done) begin
                st[15:10] <= (st[15:10] & ~md_fm) | (md_f & md_fm);
                if (md_wr)
                    reg_write({1'b0, md_r}, md_rhi, S_MDW2);
                else
                    state <= S_END;
            end
            S_MDW2: reg_write({1'b0, md_r} + 5'd1, md_rlo, S_MDE);
            S_MDE:  state <= S_END;

            // ---------------- LDCR / STCR ----------------
            S_CRM1: begin
                ccnt <= crm_cnt;
                if (cls == CL_LDCR || crm_byte)
                    op_read(K_SOP, S_CRM1B);                // LDCR operand, or STCR byte merge word
                else
                    reg_read(5'd12, S_CRM2);
            end
            S_CRM1B: begin
                dw <= mdr;
                sv <= ea_byte ? {bsel(mdr, ea[0]), 8'h00} : mdr;
                reg_read(5'd12, S_CRM2);
            end
            S_CRM2: begin
                cra   <= mdr[15:1];
                r12v  <= mdr;
                state <= S_CRM3;
            end
            S_CRM3: begin
                ml_file <= cra[4:3];                        // map-chip word (pio_map)
                ml_hi   <= cra[5];
                ml_idx  <= cra[2:0];
                if (cls == CL_LDCR) begin
                    if (crm_pv) begin
                        f_priv <= 1'b1;                     // write suppressed (§7.2)
                        state  <= S_CRM4;
                    end else if (pio_map) begin
                        ml_dw   <= 1'b1;
                        ml_data <= sv;
                        state   <= S_PIO2;
                    end else if (pio)
                        cru_call(1'b1, cra, crm_byte ? 5'd8 : 5'd16,
                                 ea_byte ? {8'h00, sv[15:8]} : sv, S_PIO2);
                    else
                        cru_call(1'b1, cra, ccnt, ea_byte ? {8'h00, sv[15:8]} : sv, S_CRM4);
                end else begin
                    if (crm_pv && !meta_cruin990) begin
                        f_priv <= 1'b1;                     // 10A: input suppressed, nothing stored
                        state  <= S_END;
                    end else begin
                        if (crm_pv)
                            f_priv <= 1'b1;                 // 99105A: stored, then the violation
                        if (pio_map)
                            state <= S_PIO1;                // ml_file, ml_idx set above
                        else if (pio)
                            cru_call(1'b0, cra, crm_byte ? 5'd8 : 5'd16, 16'h0000, S_PIO2);
                        else
                            cru_call(1'b0, cra, ccnt, 16'h0000, S_CRM5);
                    end
                end
            end
            S_PIO1: begin                                   // map-chip word read
                cdr   <= ml_rdata;
                state <= S_PIO2;
            end
            S_PIO2: begin                                   // CNT 3, 11: step R12
                if (pio_inc)
                    reg_write(5'd12, r12v + (crm_byte ? 16'd1 : 16'd2),
                              (cls == CL_LDCR) ? S_CRM4 : S_CRM5);
                else
                    state <= (cls == CL_LDCR) ? S_CRM4 : S_CRM5;
            end
            S_CRM4:                                         // LDCR status from the operand
                alu_go(ALU_MOV, ea_byte, sv, 16'h0000, 4'd0, WB_NONE, K_SOP);
            S_CRM5:                                         // STCR: store and set status
                alu_go(ALU_MOV, ea_byte, ea_byte ? {cdr[7:0], 8'h00} : cdr, 16'h0000,
                       4'd0, WB_EA, K_SOP);

            // ---------------- SBO / SBZ / TB ----------------
            S_CRB1: begin
                cra   <= mdr[15:1] + {{7{ir[7]}}, ir[7:0]};
                ccnt  <= 5'd1;
                state <= S_CRB2;
            end
            S_CRB2: begin
                if (ir[11:8] != 4'hF) begin                 // SBO, SBZ
                    if (user && cru_privaddr(cra[13:0])) begin
                        f_priv <= 1'b1;
                        state  <= S_END;
                    end else
                        cru_call(1'b1, cra, 5'd1, {15'b0, ir[11:8] == 4'hD}, S_END);
                end else begin                              // TB
                    if (user && cru_privaddr(cra[13:0]) && !meta_cruin990) begin
                        f_priv <= 1'b1;                     // EQ unchanged
                        state  <= S_END;
                    end else
                        cru_call(1'b0, cra, 5'd1, 16'h0000, S_SH1);     // EQ set in S_SH1
                end
            end

            // ---------------- shifts ----------------
            S_SH1: begin
                if (cls == CL_CRUB) begin                   // TB result
                    st[13] <= cdr[0];
                    state  <= S_END;
                end else begin                              // shift count from R0
                    acnt <= mdr[3:0];
                    reg_read({1'b0, ir[3:0]}, S_SH2);
                end
            end
            S_SH2: begin
                ea     <= radr(wp, {1'b0, ir[3:0]});
                ea_reg <= 1'b1;
                ea_m2  <= 1'b0;
                case (ir[9:8])
                    2'd0:    alu_go(ALU_SRA, 1'b0, mdr, 16'h0000, acnt, WB_EA, K_WS);
                    2'd1:    alu_go(ALU_SRL, 1'b0, mdr, 16'h0000, acnt, WB_EA, K_WS);
                    2'd2:    alu_go(ALU_SLA, 1'b0, mdr, 16'h0000, acnt, WB_EA, K_WS);
                    default: alu_go(ALU_SRC, 1'b0, mdr, 16'h0000, acnt, WB_EA, K_WS);
                endcase
            end

            // ---------------- Format VI, BIND, XOP ----------------
            S_F6A: begin
                if (cls == CL_XOP)
                    // XOP: vector at >0040 + 4n through map 0; R11 = operand address
                    cs_start(CS_XOP, {10'b0, ir[9:6], 2'b00} + 16'h0040, K_INTA, 3'd0, 4'd0);
                else if (cls == CL_BIND)
                    op_read(K_SOP, S_BIND2);
                else begin
                    case (ir[9:6])
                        F6_BLWP: cs_start(CS_BLWP, ea, K_SOP, curmap, 4'd0);
                        F6_B: begin
                            pc    <= {ea[15:1], 1'b0};
                            state <= S_END;
                        end
                        F6_X:    op_read(K_SOP, S_X1);
                        F6_CLR:  alu_go(ALU_CLR,  1'b0, 16'h0000, 16'h0000, 4'd0, WB_EA, K_SOP);
                        F6_SETO: alu_go(ALU_SETO, 1'b0, 16'h0000, 16'h0000, 4'd0, WB_EA, K_SOP);
                        F6_BL:   reg_write(5'd11, pc, S_BL2);
                        F6_LDS, F6_LDD: begin
                            if (user) begin
                                f_priv <= 1'b1;             // operand address evaluated only
                                state  <= S_END;
                            end else
                                ld_start(ea, 2'd2, ea_m2 && !ea_reg, ea_reg ? K_WS : K_GM);
                        end
                        F6_ABS:  op_read(K_SOPL, S_F6B);
                        default: op_read(K_SOP, S_F6B);
                    endcase
                end
            end
            S_F6B: begin
                case (ir[9:6])
                    F6_NEG:  alu_go(ALU_NEG,  1'b0, mdr,      16'h0000, 4'd0, WB_EA, K_SOP);
                    F6_INV:  alu_go(ALU_INV,  1'b0, mdr,      16'h0000, 4'd0, WB_EA, K_SOP);
                    F6_INC:  alu_go(ALU_ADD,  1'b0, 16'd1,    mdr,      4'd0, WB_EA, K_SOP);
                    F6_INCT: alu_go(ALU_ADD,  1'b0, 16'd2,    mdr,      4'd0, WB_EA, K_SOP);
                    F6_DEC:  alu_go(ALU_SUB,  1'b0, 16'd1,    mdr,      4'd0, WB_EA, K_SOP);
                    F6_DECT: alu_go(ALU_SUB,  1'b0, 16'd2,    mdr,      4'd0, WB_EA, K_SOP);
                    F6_SWPB: alu_go(ALU_SWPB, 1'b0, mdr,      16'h0000, 4'd0, WB_EA, K_SOP);
                    default: begin                          // ABS: interrupts deferred after it (sim990)
                        inh <= 1'b1;
                        alu_go(ALU_ABS, 1'b0, mdr, 16'h0000, 4'd0, WB_EA, K_SOP);
                    end
                endcase
            end
            S_X1: begin
                ir    <= mdr;
                state <= S_DECODE;
            end
            S_BL2: begin
                pc    <= {ea[15:1], 1'b0};
                state <= S_END;
            end
            S_BIND2: begin
                pc    <= {mdr[15:1], 1'b0};
                state <= S_END;
            end

            // ---------------- map-file loads (LMF, LDS, LDD) ----------------
            S_LD: begin
                if (ld_i == 3'd6) begin
                    ml_commit <= 1'b1;
                    ml_file   <= ld_file;
                    if (cls == CL_F6) begin
                        if (ir[9:6] == F6_LDS) lds_nxt <= 1'b1;
                        else                   ldd_nxt <= 1'b1;
                        inh <= 1'b1;                        // until the next instruction completes
                    end
                    state <= S_END;
                end else
                    mem_call(1'b0, ld_base + {12'b0, ld_i, 1'b0}, 16'h0000, ld_kind,
                             ld_m2 ? 3'd2 : curmap, 1'b0, S_LD1);
            end
            S_LD1: begin
                ml_we   <= 1'b1;
                ml_idx  <= ld_i;
                ml_data <= mdr;
                ld_i    <= ld_i + 3'd1;
                state   <= S_LD;
            end
            S_LMF1: ld_start({mdr[15:1], 1'b0}, {1'b0, ir[4]}, 1'b0, K_GM);

            // ---------------- immediates (Format VIII), LIMI ----------------
            S_IM1: begin
                t1 <= mdr;
                if (cls == CL_LIMI) begin
                    if (user) f_priv <= 1'b1;
                    else      st[3:0] <= mdr[3:0];
                    state <= S_END;
                end else begin
                    case (ir[7:5])
                        F8_LWPI: begin
                            wp    <= {mdr[15:1], 1'b0};
                            state <= S_END;
                        end
                        F8_LI: begin
                            ea     <= radr(wp, {1'b0, ir[3:0]});
                            ea_reg <= 1'b1;
                            ea_m2  <= 1'b0;
                            alu_go(ALU_MOV, 1'b0, mdr, 16'h0000, 4'd0, WB_EA, K_WS);
                        end
                        default: reg_read({1'b0, ir[3:0]}, S_IM2);
                    endcase
                end
            end
            S_IM2: begin
                ea     <= radr(wp, {1'b0, ir[3:0]});
                ea_reg <= 1'b1;
                ea_m2  <= 1'b0;
                case (ir[7:5])
                    F8_AI:   alu_go(ALU_ADD, 1'b0, t1,  mdr, 4'd0, WB_EA,   K_WS);
                    F8_ANDI: alu_go(ALU_AND, 1'b0, t1,  mdr, 4'd0, WB_EA,   K_WS);
                    F8_ORI:  alu_go(ALU_SOC, 1'b0, t1,  mdr, 4'd0, WB_EA,   K_WS);
                    F8_CI:   alu_go(ALU_CMP, 1'b0, mdr, t1,  4'd0, WB_NONE, K_WS);  // register vs immediate
                    default: state <= S_END;
                endcase
            end

            // ---------------- control ----------------
            S_CTL2: begin
                case (ir[7:5])
                    3'd2: idling   <= 1'b1;                 // IDLE
                    3'd3: begin                             // RSET (990/12: also EINT)
                        st[3:0] <= 4'd0;
                        int_en  <= 1'b1;
                    end
                    3'd7: if (!x99_on)
                              lrex_nmi <= 1'b1;             // LREX (conflict 10: NMI; the
                                                            // 99115A: the CRU write only)
                    default: ;                              // CKON, CKOF: devices see the CRU write
                endcase
                state <= S_END;
            end
            S_RT1: begin
                t1 <= mdr;                                  // R15: ST
                reg_read(5'd14, S_RT2);
            end
            S_RT2: begin
                t2 <= {mdr[15:1], 1'b0};                    // R14: PC
                reg_read(5'd13, S_RT3);
            end
            S_RT3: begin
                wp    <= {mdr[15:1], 1'b0};
                pc    <= t2;
                st    <= user ? st_user_load(st, t1) : t1;
                state <= S_END;
                if (ms && msx != 2'd0) begin        // leave Macrostore (DM §7.3.2)
                    ms <= 1'b0;
                    if (msx == 2'd2)
                        f_ill <= 1'b1;              // >0382: ILLOP, then level 2
                    if (msx == 2'd3) begin          // >0384: keep LDS/LDD, no interrupt
                        lds_nxt <= lds_cur;
                        ldd_nxt <= ldd_cur;
                        inh     <= 1'b1;
                    end
                end
            end
            S_LST1: begin
                st    <= user ? st_user_load(st, mdr) : mdr;
                state <= S_END;
            end
            S_LWP1: begin
                wp    <= {mdr[15:1], 1'b0};
                state <= S_END;
            end

            // ---------------- context switch: traps, LOAD, BLWP, XOP ----------------
            S_CS0: begin
                owp <= wp;
                opc <= pc;
                ost <= st;
                mem_call(1'b0, cs_vec, 16'h0000, cs_kind, cs_map, 1'b0, S_CS1);
            end
            S_CS1: begin
                t1 <= {mdr[15:1], 1'b0};
                mem_call(1'b0, cs_vec + 16'd2, 16'h0000, cs_kind, cs_map, 1'b0, S_CS2);
            end
            S_CS2: begin
                wp <= t1;
                pc <= {mdr[15:1], 1'b0};
                case (cs_type)
                    CS_TRAP: begin
                        // 990: clear ST6 ST7 ST8 ST10 ST11, keep ST9 (sim990).
                        // 99115A: clear ST7-ST11, keep ST6 (DM §4, Table 15).
                        // Mask = level - 1.
                        st <= (st & (x99_on ? 16'hFE00 : 16'hFC40)) | {12'h000, cs_mask};
                    end
                    CS_RESET: st <= 16'h0000;
                    // set ST6; clear ST7 ST8 (990) or ST7-ST11 (99115A, DM §10.5.4)
                    CS_XOP:   st <= (st & (x99_on ? 16'hFE0F : 16'hFE7F)) | 16'h0200;
                    default:  ;                                     // BLWP: ST unchanged
                endcase
                state <= S_CS3;
            end
            S_CS3: begin
                if (cs_type == CS_XOP) begin
                    // R11 of the new workspace = the operand address
                    mem_call(1'b1, radr(t1, 5'd11), ea, K_WS, curmap, 1'b0, S_CS4);
                end else
                    state <= S_CS4;
            end
            S_CS4: reg_write(5'd13, owp, S_CS5);
            S_CS5: reg_write(5'd14, opc, S_CS6);
            S_CS6: begin
                lds_cur <= 1'b0; ldd_cur <= 1'b0; lds_nxt <= 1'b0; ldd_nxt <= 1'b0;
                inh     <= 1'b1;                    // the first instruction runs first
                if (cs_type == CS_TRAP || cs_type == CS_RESET)
                    mem_call(1'b1, radr(wp, 5'd15), ost, K_WS, curmap, 1'b0, S_BOUND);
                else
                    mem_call(1'b1, radr(wp, 5'd15), ost, K_WS, curmap, 1'b0, S_END);
            end

            // ---------------- end of instruction ----------------
            S_END: begin
                if (f_priv) err_privop <= 1'b1;
                if (f_af)   err_af     <= 1'b1;
                if (f_so)   err_so     <= 1'b1;
                if (f_ill) begin
                    err_illop  <= 1'b1;
                    illop_trap <= 1'b1;
                end
                f_priv <= 1'b0;
                f_af   <= 1'b0;
                f_so   <= 1'b0;
                f_cw   <= 1'b0;
                f_ill  <= 1'b0;
                // LDS/LDD apply to the next instruction only. In Macrostore
                // that instruction is the MID being emulated, so the flags
                // hold until the routine leaves (DM §8.3: >0380 and >0382
                // clear them, >0384 carries them on, in S_RT3).
                if (!ms) begin
                    lds_cur <= lds_nxt;
                    ldd_cur <= ldd_nxt;
                end
                lds_nxt <= 1'b0;
                ldd_nxt <= 1'b0;
                // An error pulse reaches the error register's level-2
                // request (err_irq) one cycle later: wait for it so the
                // trap is taken at this boundary. After a CRU write, wait
                // too: a request it clears reaches irq_pend_r a clock late.
                state   <= (f_priv || f_af || f_so || f_cw) ? S_ERRW : S_BOUND;
            end

            S_ERRW: state <= S_BOUND;

            // The 990/12 states sit under default, inside a constant test,
            // so a build with ISA12 = 0 has none of their logic: as plain
            // case items they stay in the netlist, since synthesis can't
            // tell that the state register never takes their values.
            default:
                if (ISA12 != 0) begin
                    case (state)
`include "core12.vh"
                    default: state <= S_RESET;
                    endcase
                end else
                    state <= S_RESET;
            endcase
        end
    end

endmodule

`default_nettype wire
