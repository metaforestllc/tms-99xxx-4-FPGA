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

module core (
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
    // metaregister bits used by RTL 1 (§10.4)
    input  wire        meta_cruin990,
    // mapper load (staging words, then commit)
    output reg         ml_we,
    output reg  [2:0]  ml_idx,
    output reg  [15:0] ml_data,
    output reg         ml_commit,
    output reg  [1:0]  ml_file,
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
    localparam [5:0]
        S_RESET = 6'd0,  S_BOUND = 6'd1,  S_IF    = 6'd2,  S_DECODE = 6'd3,
        S_MEM   = 6'd4,  S_CRU   = 6'd5,
        S_EA    = 6'd6,  S_EA1   = 6'd7,  S_EA2   = 6'd8,  S_EA2B  = 6'd9,
        S_EA3   = 6'd10, S_EA3B  = 6'd11,
        S_F1S   = 6'd12, S_F1SV  = 6'd13, S_F1D   = 6'd14, S_F1DV  = 6'd15,
        S_ALU   = 6'd16, S_END   = 6'd17,
        S_CS0   = 6'd18, S_CS1   = 6'd19, S_CS2   = 6'd20, S_CS3   = 6'd21,
        S_CS4   = 6'd22, S_CS5   = 6'd23, S_CS6   = 6'd24,
        S_MDS   = 6'd25, S_MD1   = 6'd26, S_MD2   = 6'd27, S_MDW   = 6'd28,
        S_MDW2  = 6'd29, S_MDE   = 6'd30,
        S_CRM1  = 6'd31, S_CRM1B = 6'd32, S_CRM2  = 6'd33, S_CRM3  = 6'd34,
        S_CRM4  = 6'd35,
        S_CRB1  = 6'd36, S_CRB2  = 6'd37,
        S_SH1   = 6'd38, S_SH2   = 6'd39,
        S_F6A   = 6'd40, S_F6B   = 6'd41, S_X1    = 6'd42, S_BL2   = 6'd43,
        S_BIND2 = 6'd44,
        S_LD    = 6'd45, S_LD1   = 6'd46,
        S_IM1   = 6'd47, S_IM2   = 6'd48,
        S_LMF1  = 6'd49, S_CTL2  = 6'd50,
        S_RT1   = 6'd51, S_RT2   = 6'd52, S_RT3   = 6'd53,
        S_LST1  = 6'd54, S_LWP1  = 6'd55, S_CRM5  = 6'd56, S_ERRW  = 6'd57;

    // Instruction classes
    localparam [4:0]
        CL_F1   = 5'd0,  CL_F3   = 5'd1,  CL_XOP  = 5'd2,  CL_LDCR = 5'd3,
        CL_STCR = 5'd4,  CL_MPY  = 5'd5,  CL_DIV  = 5'd6,  CL_JMP  = 5'd7,
        CL_CRUB = 5'd8,  CL_SHIFT= 5'd9,  CL_F6   = 5'd10, CL_BIND = 5'd11,
        CL_DIVS = 5'd12, CL_MPYS = 5'd13, CL_F8   = 5'd14, CL_LIMI = 5'd15,
        CL_LMF  = 5'd16, CL_CTL  = 5'd17, CL_LST  = 5'd18, CL_LWP  = 5'd19,
        CL_ILL  = 5'd20;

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
    reg [5:0]  state, mret, ea_ret;
    reg [15:0] pc, wp, st, ir, ipc;     // ipc: address of the current instruction
    reg [15:0] mdr;                     // data from the last memory read
    reg [15:0] cdr;                     // data from the last CRU read
    reg [4:0]  cls;

    // operand evaluation
    reg [1:0]  ea_t;
    reg [3:0]  ea_r;
    reg        ea_byte;                 // byte operand (autoincrement by 1)
    reg        ea_m2;                   // operand data through map file 2 (LDS/LDD)
    reg        ea_reg;                  // operand is a register (mode 0)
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
    reg [1:0]  cs_map;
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
    reg        abort;                   // mapping error: abandon the instruction

    wire       user   = st[8];
    wire [1:0] curmap = {1'b0, st[7]};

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
        input [1:0]  mp;
        input        byt;
        input [5:0]  ret;
        begin
            m_req   <= 1'b1;
            m_we    <= we;
            m_la    <= a;
            m_wdata <= wd;
            m_kind  <= kind;
            m_map   <= mp;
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
        input [5:0]  ret;
        begin
            c_req   <= 1'b1;
            c_we    <= we;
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
        input [5:0] ret;
        begin
            ea_t    <= t;
            ea_r    <= r;
            ea_byte <= byt;
            ea_m2   <= m2;
            ea_ret  <= ret;
            state   <= S_EA;
        end
    endtask

    // Read the operand at ea (word containing it).
    task op_read;
        input [3:0] kind;
        input [5:0] ret;
        begin
            mem_call(1'b0, {ea[15:1], 1'b0}, 16'h0000, ea_reg ? K_WS : kind,
                     (ea_m2 && !ea_reg) ? 2'd2 : curmap, ea_byte, ret);
        end
    endtask

    // Write the operand at ea.
    task op_write;
        input [15:0] d;
        input [3:0]  kind;
        input [5:0]  ret;
        begin
            mem_call(1'b1, {ea[15:1], 1'b0}, d, ea_reg ? K_WS : kind,
                     (ea_m2 && !ea_reg) ? 2'd2 : curmap, ea_byte, ret);
        end
    endtask

    task reg_read;
        input [4:0] r;
        input [5:0] ret;
        begin
            mem_call(1'b0, radr(wp, r), 16'h0000, K_WS, curmap, 1'b0, ret);
        end
    endtask

    task reg_write;
        input [4:0]  r;
        input [15:0] d;
        input [5:0]  ret;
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

    task cs_start;
        input [1:0]  typ;
        input [15:0] vec;
        input [3:0]  kind;
        input [1:0]  mp;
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

    // Interrupt selection at an instruction boundary.
    wire [3:0] lvl_sel  = (err_irq && (!irq_pend || irq_lvl >= 4'd2)) ? 4'd2 : irq_lvl;
    wire       lvl_any  = err_irq || irq_pend;
    wire       lvl_take = lvl_any && (lvl_sel <= st[3:0]) && (lvl_sel != 4'd0);
    wire       from_ic  = irq_pend && (lvl_sel == irq_lvl) && !(err_irq && irq_lvl == 4'd2);

    always @(posedge clk) begin
        // one-cycle pulses
        irq_ack    <= 1'b0;
        nmi_ack    <= 1'b0;
        restart    <= 1'b0;
        err_privop <= 1'b0;
        err_illop  <= 1'b0;
        err_map    <= 1'b0;
        err_af     <= 1'b0;
        ml_we      <= 1'b0;
        ml_commit  <= 1'b0;
        md_start   <= 1'b0;

        if (rst) begin
            state   <= S_RESET;
            m_req   <= 1'b0; m_we <= 1'b0; m_byte <= 1'b0; m_la <= 16'h0000;
            m_wdata <= 16'h0000; m_kind <= K_IAQ; m_map <= 2'd0;
            c_req   <= 1'b0; c_we <= 1'b0; c_addr <= 15'h0000; c_cnt <= 5'd0;
            c_wdata <= 16'h0000;
            irq_ack_lvl <= 4'd0;
            ml_idx  <= 3'd0; ml_data <= 16'h0000; ml_file <= 2'd0;
            pc <= 16'h0000; wp <= 16'h0000; st <= 16'h0000; ir <= 16'h0000;
            ipc <= 16'h0000; mdr <= 16'h0000; cdr <= 16'h0000; cls <= CL_ILL;
            mret <= S_RESET; ea_ret <= S_RESET;
            ea_t <= 2'd0; ea_r <= 4'd0; ea_byte <= 1'b0; ea_m2 <= 1'b0; ea_reg <= 1'b0;
            ea <= 16'h0000; sv <= 16'h0000; dw <= 16'h0000; t1 <= 16'h0000; t2 <= 16'h0000;
            aop <= ALU_MOV; abop <= 1'b0; as_ <= 16'h0000; ad <= 16'h0000; acnt <= 4'd0;
            wb <= WB_NONE; wkind <= K_SOP;
            md_op <= MD_MPY; md_src <= 16'h0000; md_hi <= 16'h0000; md_lo <= 16'h0000;
            md_r <= 4'd0;
            cra <= 15'h0000; ccnt <= 5'd0;
            cs_type <= CS_RESET; cs_vec <= 16'h0000; cs_kind <= K_INTA; cs_map <= 2'd0;
            cs_mask <= 4'd0; owp <= 16'h0000; opc <= 16'h0000; ost <= 16'h0000;
            ld_base <= 16'h0000; ld_i <= 3'd0; ld_file <= 2'd0; ld_m2 <= 1'b0;
            ld_kind <= K_SOP;
            lds_cur <= 1'b0; ldd_cur <= 1'b0; lds_nxt <= 1'b0; ldd_nxt <= 1'b0;
            inh <= 1'b0; idling <= 1'b0; lrex_nmi <= 1'b0; illop_trap <= 1'b0;
            f_priv <= 1'b0; f_ill <= 1'b0; f_af <= 1'b0; abort <= 1'b0;
        end else begin
            case (state)

            // ---------------- reset: LOAD through >FFFC (§5.3) ----------------
            S_RESET: begin
                st <= 16'h0000;
                cs_start(CS_RESET, 16'hFFFC, K_INTA, 2'd0, 4'd0);
            end

            // ---------------- instruction boundary (§6.4) ----------------
            S_BOUND: begin
                if (!inh && (nmi_pend || lrex_nmi)) begin
                    idling <= 1'b0;
                    restart <= 1'b1;
                    if (lrex_nmi) lrex_nmi <= 1'b0;
                    else          nmi_ack  <= 1'b1;
                    cs_start(CS_TRAP, 16'hFFFC, K_INTA, 2'd0, 4'd0);
                end else if (!inh && illop_trap) begin
                    // Illegal opcode: level 2 regardless of the mask (§6.3).
                    idling     <= 1'b0;
                    illop_trap <= 1'b0;
                    cs_start(CS_TRAP, 16'h0008, K_INTA, 2'd0, 4'd1);
                end else if (!inh && lvl_take) begin
                    idling <= 1'b0;
                    if (from_ic) begin
                        irq_ack     <= 1'b1;
                        irq_ack_lvl <= lvl_sel;
                    end
                    cs_start(CS_TRAP, {10'b0, lvl_sel, 2'b00}, K_INTA, 2'd0, lvl_sel - 4'd1);
                end else if (idling) begin
                    state <= S_BOUND;               // IDLE: wait for an interrupt
                end else begin
                    inh <= 1'b0;
                    ipc <= pc;
                    mem_call(1'b0, pc, 16'h0000, K_IAQ, curmap, 1'b0, S_IF);
                    pc  <= pc + 16'd2;
                end
            end

            S_IF: begin
                ir    <= mdr;
                state <= S_DECODE;
            end

            // ---------------- memory and CRU calls ----------------
            S_MEM: if (m_ack) begin
                m_req <= 1'b0;
                mdr   <= m_rdata;
                if (m_err || m_tlto) begin
                    // Mapping error (§8.4) or no memory (§9): abandon the
                    // instruction; no later writes. memsys flags the TILINE
                    // timeout in the error register itself.
                    if (m_err) err_map <= 1'b1;
                    abort <= 1'b1;
                    state <= S_END;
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
                reg_write({1'b0, ea_r}, mdr + (ea_byte ? 16'd1 : 16'd2), S_EA3B);
            end
            S_EA3B: state <= ea_ret;

            // ---------------- decode ----------------
            S_DECODE: begin
                f_priv <= 1'b0;
                f_ill  <= 1'b0;
                f_af   <= 1'b0;
                abort  <= 1'b0;
                if (ir[15:14] != 2'b00) begin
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
                            if (st[4]) begin                // ST11: Macrostore -> illegal (§6.3)
                                cls   <= CL_ILL;
                                f_ill <= 1'b1;
                                state <= S_END;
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
                end else if (ir[15:10] == 6'b000001) begin  // Format VI
                    cls <= CL_F6;
                    ea_start(ir[5:4], ir[3:0], 1'b0,
                             lds_cur && ir[9:6] != F6_BLWP && ir[9:6] != F6_B && ir[9:6] != F6_BL,
                             S_F6A);
                end else if (ir[15:6] == 10'b0000000101) begin   // BIND
                    cls <= CL_BIND;
                    ea_start(ir[5:4], ir[3:0], 1'b0, lds_cur, S_F6A);
                end else if (ir[15:6] == 10'b0000000110) begin   // DIVS
                    cls <= CL_DIVS;
                    ea_start(ir[5:4], ir[3:0], 1'b0, lds_cur, S_F1S);
                end else if (ir[15:6] == 10'b0000000111) begin   // MPYS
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
                end else if (ir[15:8] == 8'h03 && ir[7:5] >= 3'd2 && ir[7:4] != 4'hF) begin
                    // IDLE RSET RTWP CKON CKOF LREX (>0340->03EF)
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
                end else if (ir[15:4] == 12'h008) begin     // LST
                    cls <= CL_LST;
                    reg_read({1'b0, ir[3:0]}, S_LST1);
                end else if (ir[15:4] == 12'h009) begin     // LWP
                    cls <= CL_LWP;
                    reg_read({1'b0, ir[3:0]}, S_LWP1);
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
                    f_af <= 1'b1;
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
                state <= S_CRM3;
            end
            S_CRM3: begin
                if (cls == CL_LDCR) begin
                    if (user && (cru_privaddr(cra[13:0]) || cru_privaddr(cra_last))) begin
                        f_priv <= 1'b1;                     // write suppressed (§7.2)
                        state  <= S_CRM4;
                    end else
                        cru_call(1'b1, cra, ccnt, ea_byte ? {8'h00, sv[15:8]} : sv, S_CRM4);
                end else begin
                    if (user && (cru_privaddr(cra[13:0]) || cru_privaddr(cra_last)) && !meta_cruin990) begin
                        f_priv <= 1'b1;                     // 10A: input suppressed, nothing stored
                        state  <= S_END;
                    end else begin
                        if (user && (cru_privaddr(cra[13:0]) || cru_privaddr(cra_last)))
                            f_priv <= 1'b1;                 // 99105A: stored, then the violation
                        cru_call(1'b0, cra, ccnt, 16'h0000, S_CRM5);
                    end
                end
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
                    cs_start(CS_XOP, {10'b0, ir[9:6], 2'b00} + 16'h0040, K_INTA, 2'd0, 4'd0);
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
                             ld_m2 ? 2'd2 : curmap, 1'b0, S_LD1);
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
                    3'd3: st[3:0]  <= 4'd0;                 // RSET
                    3'd7: lrex_nmi <= 1'b1;                 // LREX (conflict 10: NMI)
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
                        // clear ST6 ST7 ST8 ST10 ST11, keep ST9 (sim990); mask = level - 1
                        st <= (st & 16'hFC40) | {12'h000, cs_mask};
                    end
                    CS_RESET: st <= 16'h0000;
                    CS_XOP:   st <= (st & 16'hFE7F) | 16'h0200;     // set ST6, clear ST7 ST8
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
                if (f_ill) begin
                    err_illop  <= 1'b1;
                    illop_trap <= 1'b1;
                end
                f_priv <= 1'b0;
                f_af   <= 1'b0;
                f_ill  <= 1'b0;
                // LDS/LDD apply to the next instruction only.
                lds_cur <= lds_nxt;
                ldd_cur <= ldd_nxt;
                lds_nxt <= 1'b0;
                ldd_nxt <= 1'b0;
                // An error pulse reaches the error register's level-2
                // request (err_irq) one cycle later: wait for it so the
                // trap is taken at this boundary.
                state   <= (f_priv || f_af) ? S_ERRW : S_BOUND;
            end

            S_ERRW: state <= S_BOUND;

            default: state <= S_RESET;
            endcase
        end
    end

endmodule

`default_nettype wire
