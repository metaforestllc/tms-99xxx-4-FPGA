`timescale 1ns / 1ps
`default_nettype none
// crusys.v - CRU dispatch and the internal CRU devices
// (docs/rtl1-core-spec.md §4.2, §6.6, §8.4, §10).
//
// Bit addresses below are CRU bit addresses (software R12 value / 2).
//
//   >0F62->0F67  external instructions (§6.6, offsets tentative): a write
//                pulses xi_idle, xi_rset, xi_ckon, xi_ckof or xi_lrex
//   >0FD0->0FDF  map control, CRU >1FA0 (§8.4): bit 3 map enable
//                (read/write, held in the mapper), bit 4 SBO clears the
//                mapping error (error bit 11)
//   >0FE0->0FEF  error register, CRU >1FC0 (§10.1): bits 0-3 the CPU ID
//                (>0002 10A, >0001 /12, >0003 99115A, decision 82);
//                bits 4-15 set by the error pulses; a written bit takes the
//                written value (SBZ clears, SBO sets, as sim990)
//   >0FF0->0FFF  front panel, CRU >1FE0 (§10.3): writes latch the lights;
//                reads 0 (switches open)
//   >3F80->3F8F  Macrostore load port address, CRU >7F00 (decision 77,
//                spec §6.10): a byte address, read/write bit by bit
//   >3F90->3F9F  Macrostore load port data, CRU >7F20: a 16-bit LDCR writes
//                the word at the address, an STCR reads it (a byte read gives
//                its left byte); either adds 2 to the address. A write of
//                another width is ignored. Beyond the RAM: reads 0, writes
//                are dropped. Both ports read 0 in a build without Macrostore.
//   >3FB0->3FBF  boot control, CRU >7F60 (§10.8): bit 0 the BIOS overlay;
//                a write sets the pending value, a restart applies it;
//                reads bit 0 active, bit 1 pending
//   >3FA0->3FA2  99115A setup fields, CRU >7F40 (§6.9, decision 73): bit 0
//                MID mode, bits 1-2 mapper (0 10A, 1 99000-style, 2 none);
//                a write sets the pending value, a restart applies it;
//                reads the pending value; bit 3 the Macrostore lock (decision
//                82): a 1 sets it at once, only a hard reset clears it, and
//                load-port writes are dropped while it is set; bits 4-6
//                the mapper options of decision 83 (protection, I/D
//                separation, LDS/LDD to I space), and bits 7-8 those of
//                decision 85 (mapped supervisor, restartable faults),
//                read/write, acting at once, cleared only by a hard reset; s99_map is the active mapper
//                field under code 4 and 0 under any other code
//   >3FD0->3FDF  setup register, CRU >7FA0 (§10.4): the pending device map
//                (bits 0-12, read/write) and the pending personality code
//                (bits 13-15, read-only)
//   >3FE0->3FEF  core ID, CRU >7FC0 (§10.4): read-only CORE_ID
//   >3FF0->3FFF  metaregister, CRU >7FE0 (§10.4): bits 0-12 read/write;
//                bits 13-15 the personality field: reads the active code,
//                a write sets the pending code (below)
//   >4FA0->4FA7  the disk controller's W0-W7 under code 4 (decision 74;
//                R12 >9F40->9F4E, parallel I/O): a word transfer reads or
//                writes the register through dq_*; a byte read gives its
//                left byte; a byte write is ignored
//   other        x_rdata (devices outside crusys) or 0
//
// Privilege is decided in the core (§4.2); c_priv is not used here.
// A read samples all bits of the field in one cycle, and rd_stb is high in
// that cycle (with the core's c_addr and c_cnt) for devices whose state
// depends on being read (the 9902's receive buffer). A write is applied one
// bit per cycle in ascending address order (the device rule of
// compatibility-modes.md); every written bit also appears on the wb_*
// strobe for devices outside crusys.
// Field bit k (LSB = bit 0 here, TI bit 15) is CRU bit c_addr + k.
//
// Error register value bit k is CRU bit >0FE0 + k, so STCR 16 at >1FC0
// returns it unchanged (>0002 on a 10A with no errors).
// err_irq follows an err_* pulse by one cycle (core requirement, §6.4).
//
// RSET (§6.5, §6.6): clears error bits 4-15, as sim990 does (Claude's
// choice); the metaregister, the mapper and the panel are kept. Devices
// outside crusys reset themselves from xi_rset.
//
// Personality (decision 63; §10.4; the design is Claude's): an active and a
// pending copy of the code and the device map. A write transaction that
// touches the metaregister field (>7FFA->7FFE) ends by checking the code it
// built (bits it didn't write keep the pending code's value): a code in
// PERS_OK becomes the pending code and loads that code's default map into
// the pending map; any other code is refused and nothing changes. Writes to
// the setup register change the pending map. restart (the core takes NMI,
// from the pin or LREX) copies the pending copy into the active one. Hard
// reset makes both code 0 (990/10A) with its defaults. The active copy
// drives pers, eia_sel and the interrupt levels, and the CPU ID in error
// bits 0-3 (/10A >0002, /12 >0001, /10 >0000).
// Device map, as the setup register's value bits: 0-3 line clock level,
// 4-7 console level, 8-11 disk level, 12 console model (1 = EIA at >0000).

module crusys #(
    parameter [15:0] CORE_ID = 16'h3C1C,  // §10.4, decision 51
    parameter [7:0]  PERS_OK = 8'h01,     // personality codes this build accepts (bit n = code n)
    // Macrostore RAM (decision 77, spec §6.10): 2^MS_AW words, built when
    // the build accepts code 4 (the 99115A)
    parameter integer MS_AW  = 12
) (
    input  wire        clk,
    input  wire        rst,
    // core CRU port (§4.2)
    input  wire        c_req,
    input  wire        c_we,
    input  wire [14:0] c_addr,
    input  wire [4:0]  c_cnt,
    input  wire [15:0] c_wdata,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire        c_priv,
    /* verilator lint_on UNUSEDSIGNAL */
    output reg  [15:0] c_rdata,
    output wire        c_ack,
    // error sources (one-cycle pulses)
    input  wire        err_privop,
    input  wire        err_illop,
    input  wire        err_map,
    input  wire        err_af,
    input  wire        err_so,          // 990/12 stack overflow (error bit 8, >0080)
    input  wire        err_tlto,
    output wire        err_irq,
    output wire [15:0] errbits,
    // mapper control
    output reg         men_we,
    output reg         men_d,
    input  wire        map_en,
    // panel and control block
    output reg  [15:0] panel_lights,
    output wire [15:0] meta,
    // personality (§10.4)
    input  wire        restart,     // core: NMI taken
    input  wire        ovl_init,    // BIOS overlay at hard reset (§10.8): 1 if the build has a BIOS
    input  wire [2:0]  pers_init,   // personality code at hard reset (0 = 990/10A)
    output wire        ovl,         // active BIOS overlay
    output wire [2:0]  pers,        // active code
    output wire        eia_sel,     // active console model
    output wire [1:0]  s99_map,     // 99115A mapper setting (0 under other codes)
    output wire [4:0]  s99_xm,      // 99115A mapper options (decisions 83, 85): {RST, MSV, LDI, IDS, PROT}
    // Macrostore (decision 77, spec §6.10): the core's port (one-cycle
    // request, ms_ack one cycle later with the data) and the MID mode
    input  wire        ms_req,
    /* verilator lint_off UNUSEDSIGNAL */   // without Macrostore in the build
    input  wire        ms_we,
    input  wire [15:0] ms_a,
    input  wire [15:0] ms_wd,
    /* verilator lint_on UNUSEDSIGNAL */
    output wire [15:0] ms_rdata,
    output reg         ms_ack,
    output wire        ms_on,       // MID mode 1 under code 4: MID opcodes enter Macrostore
    output wire [3:0]  clk_lvl,
    output wire [3:0]  con_lvl,
    output wire [3:0]  dsk_lvl,
    // external instructions (one-cycle pulses)
    output reg         xi_idle,
    output reg         xi_rset,
    output reg         xi_ckon,
    output reg         xi_ckof,
    output reg         xi_lrex,
    // devices outside crusys
    output reg         wb_we,
    output reg  [14:0] wb_addr,
    output reg         wb_d,
    input  wire [15:0] x_rdata,     // field read by c_addr/c_cnt, OR-ed in
    output wire        rd_stb,      // the cycle a read samples the field
    // the disk controller's registers under code 4 (decision 74)
    output reg         dq_req,
    output reg         dq_we,
    output reg  [2:0]  dq_wa,
    output reg  [15:0] dq_wdata,
    input  wire [15:0] dq_rdata,
    input  wire        dq_ack
);

    localparam [14:0] A_XI   = 15'h0F60,   // external instructions >0F62->0F67
                      A_MAP  = 15'h0FD0,
                      A_ERR  = 15'h0FE0,
                      A_PAN  = 15'h0FF0,
                      A_MSA  = 15'h3F80,
                      A_MSD  = 15'h3F90,
                      A_SET2 = 15'h3FA0,
                      A_BOOT = 15'h3FB0,
                      A_SET  = 15'h3FD0,
                      A_ID   = 15'h3FE0,
                      A_META = 15'h3FF0;

    reg [15:4] eb;                          // error bits 4-15
    reg [3:0]  cpuid;
    assign errbits = {eb, cpuid};           // bits 0-3: CPU ID
    assign err_irq = |eb;

    // ---------------- personality ----------------
    reg [12:0] meta_lo;                     // metaregister bits 0-12
    reg [2:0]  a_code, p_code, w_code;      // active, pending, being written
    reg [12:0] a_map, p_map;
    reg        w_touch;                     // this write touched the field
    reg        a_ovl, p_ovl;                // BIOS overlay, active and pending
    // 99115A setup fields, active and pending. The active MID mode (a_s2[0])
    // has no effect until MID RAM exists (spec §6.9).
    /* verilator lint_off UNUSEDSIGNAL */
    reg [2:0]  a_s2;
    /* verilator lint_on UNUSEDSIGNAL */
    reg [2:0]  p_s2;
    // Macrostore lock (decision 82): >7F40 bit 3, set by a write of 1, takes
    // effect at once, cleared only by a hard reset; load-port writes are
    // dropped while it is set
    reg        ms_lock;
    // Mapper options (decisions 83, 85): >7F40 bit 4 protection, bit 5 I/D
    // separation, bit 6 LDS/LDD to I space, bit 7 mapped supervisor (these
    // four for mapper setting 1 only), bit 8 restartable faults (either
    // mapper); act at once, kept over a restart, cleared by a hard reset
    reg [4:0]  xm;
    assign ovl = a_ovl;

    function [12:0] defmap;                 // {model, disk, console, clock}
        input [2:0] code;
        begin
            case (code)
                3'd1, 3'd2: defmap = {1'b1, 4'd13, 4'd6, 4'd5};  // 990/12, 990/10
                3'd4:       defmap = {1'b0, 4'd13, 4'd8, 4'd5};  // 99115A: the 10A's (decision 84)
                default:    defmap = {1'b0, 4'd13, 4'd8, 4'd5};  // 990/10A
            endcase
        end
    endfunction

    always @(*) begin
        case (a_code)
            3'd0:    cpuid = 4'b0010;
            3'd1:    cpuid = 4'b0001;
            3'd4:    cpuid = 4'b0011;   // 99115A (decision 82; the 99000 has none)
            default: cpuid = 4'b0000;
        endcase
    end

    assign meta    = {a_code, meta_lo};
    assign pers    = a_code;
    assign eia_sel = a_map[12];
    assign dsk_lvl = a_map[11:8];
    assign con_lvl = a_map[7:4];
    assign clk_lvl = a_map[3:0];
    wire [15:0] setup = {p_code, p_map};
    assign s99_map = (a_code == 3'd4) ? a_s2[2:1] : 2'd0;
    assign s99_xm  = (a_code == 3'd4) ? xm : 5'd0;

    // ---------------- Macrostore RAM (decision 77) ----------------
    // One port, the core's request or the load port's: they never meet, as
    // the core makes one memory or CRU request at a time.
    localparam MS_EN = PERS_OK[4] && (MS_AW > 0);
    localparam integer MS_W = (MS_AW > 0) ? MS_AW : 1;
    reg  [15:0] lp_a;                       // load port address (bytes)
    /* verilator lint_off UNUSEDSIGNAL */   // bit 0; lp_we without Macrostore
    reg         lp_we;
    wire [15:0] ram_a  = ms_req ? ms_a : lp_a;
    /* verilator lint_on UNUSEDSIGNAL */
    wire        ram_in = (ram_a[15:1] >> MS_W) == 15'd0;
    reg  [15:0] ram_q;
    reg         ram_ok;
    assign ms_rdata = ram_ok ? ram_q : 16'h0000;
    assign ms_on    = MS_EN && (a_code == 3'd4) && a_s2[0];
    generate
        if (MS_EN) begin : g_ms
            reg [15:0] mram [0:(1 << MS_W) - 1];
            wire [MS_W-1:0] ra = ram_a[MS_W:1];
            always @(posedge clk) begin
                if ((ms_req ? ms_we : lp_we) && ram_in)
                    mram[ra] <= ms_req ? ms_wd : c_wdata;
                ram_q <= mram[ra];
            end
        end else begin : g_nms
            always @(posedge clk) ram_q <= 16'h0000;
        end
    endgenerate
    always @(posedge clk) begin
        ms_ack <= ms_req && !rst;
        ram_ok <= ram_in;
    end

    // ---------------- read: every bit of the field in parallel ----------------
    function rbit;
        input [14:0] a;
        input [15:0] e;
        input        men;
        input [15:0] m;
        input [15:0] su;
        input [1:0]  bc;
        input [8:0]  s2;
        input [15:0] la;
        begin
            case (a[14:4])
                A_SET2[14:4]: rbit = (a[3:0] <= 4'd8) ? s2[a[3:0]] : 1'b0;
                A_MSA[14:4]:  rbit = MS_EN && la[a[3:0]];
                A_BOOT[14:4]: rbit = (a[3:1] == 3'd0) ? bc[a[0]] : 1'b0;
                A_SET[14:4]:  rbit = su[a[3:0]];
                A_ERR[14:4]:  rbit = e[a[3:0]];
                A_MAP[14:4]:  rbit = (a[3:0] == 4'd3) ? men : 1'b0;
                A_ID[14:4]:   rbit = CORE_ID[a[3:0]];
                A_META[14:4]: rbit = m[a[3:0]];
                default:      rbit = 1'b0;
            endcase
        end
    endfunction

    wire [15:0] ifield;
    genvar g;
    generate
        for (g = 0; g < 16; g = g + 1) begin : rd
            assign ifield[g] = rbit(c_addr + g, errbits, map_en, meta, setup, {p_ovl, a_ovl}, {xm, ms_lock, p_s2}, lp_a);
        end
    endgenerate

    // ---------------- transaction ----------------
    localparam [2:0] C_IDLE = 3'd0, C_WR = 3'd1, C_ACK = 3'd2, C_WT = 3'd3, C_DSK = 3'd4,
                     C_MS = 3'd5, C_MS2 = 3'd6;
    reg [2:0]  state;
    reg        dq_byte;                     // a byte transfer: left byte only
    reg [14:0] wa;
    reg [15:0] wd;
    reg [4:0]  wn;                          // bits still to write

    assign c_ack = (state == C_ACK);
    assign rd_stb = (state == C_IDLE) && c_req && !c_we;

    always @(posedge clk) begin
        men_we  <= 1'b0;
        wb_we   <= 1'b0;
        xi_idle <= 1'b0;
        xi_rset <= 1'b0;
        xi_ckon <= 1'b0;
        xi_ckof <= 1'b0;
        xi_lrex <= 1'b0;
        lp_we   <= 1'b0;
        if (rst) begin
            lp_a         <= 16'h0000;
            state        <= C_IDLE;
            c_rdata      <= 16'h0000;
            eb           <= 12'h000;
            men_d        <= 1'b0;
            panel_lights <= 16'h0000;
            meta_lo      <= 13'd0;
            a_code       <= pers_init;
            p_code       <= pers_init;
            w_code       <= 3'd0;
            a_map        <= defmap(pers_init);
            p_map        <= defmap(pers_init);
            w_touch      <= 1'b0;
            a_ovl        <= ovl_init;
            p_ovl        <= ovl_init;
            a_s2         <= 3'd0;
            p_s2         <= 3'd0;
            ms_lock      <= 1'b0;
            xm           <= 5'd0;
            wa           <= 15'd0;
            wd           <= 16'h0000;
            wn           <= 5'd0;
            wb_addr      <= 15'd0;
            wb_d         <= 1'b0;
            dq_req       <= 1'b0;
            dq_we        <= 1'b0;
            dq_wa        <= 3'd0;
            dq_wdata     <= 16'h0000;
            dq_byte      <= 1'b0;
        end else begin
            case (state)
                C_IDLE: if (c_req) begin
                    if (a_code == 3'd4 && c_addr[14:3] == 12'h9F4) begin
                        // the disk's registers: one word access, or a byte read
                        dq_req   <= !c_we || c_cnt == 5'd16;
                        dq_we    <= c_we;
                        dq_wa    <= c_addr[2:0];
                        dq_wdata <= c_wdata;
                        dq_byte  <= c_cnt != 5'd16;
                        c_rdata  <= 16'h0000;
                        w_touch  <= 1'b0;
                        state    <= (!c_we || c_cnt == 5'd16) ? C_DSK : C_ACK;
                    end else if (MS_EN && c_addr[14:4] == A_MSD[14:4]) begin
                        // the load port's data register: one word
                        lp_we   <= c_we && !ms_lock && (c_cnt == 5'd16 || c_cnt == 5'd0);
                        dq_byte <= c_cnt != 5'd16 && c_cnt != 5'd0;
                        c_rdata <= 16'h0000;
                        w_touch <= 1'b0;
                        state   <= C_MS;
                    end else if (c_we) begin
                        wa    <= c_addr;
                        wd    <= c_wdata;
                        wn    <= (c_cnt == 5'd0) ? 5'd16 : c_cnt;
                        w_code  <= p_code;
                        w_touch <= 1'b0;
                        state <= C_WR;
                    end else begin
                        c_rdata <= ifield | x_rdata;
                        state   <= C_ACK;
                    end
                end

                C_WR: begin
                    // one bit: CRU address wa, value wd[0]
                    wb_we   <= 1'b1;
                    wb_addr <= wa;
                    wb_d    <= wd[0];
                    case (wa[14:4])
                        A_ERR[14:4]:
                            if (wa[3:2] != 2'b00) eb[wa[3:0]] <= wd[0];
                        A_MAP[14:4]:
                            if (wa[3:0] == 4'd3) begin
                                men_we <= 1'b1;
                                men_d  <= wd[0];
                            end else if (wa[3:0] == 4'd4 && wd[0])
                                eb[11] <= 1'b0;
                        A_PAN[14:4]:
                            panel_lights[wa[3:0]] <= wd[0];
                        A_META[14:4]:
                            if (wa[3:0] >= 4'd13) begin
                                case (wa[1:0])          // >7FFA, >7FFC, >7FFE
                                    2'd1:    w_code[0] <= wd[0];
                                    2'd2:    w_code[1] <= wd[0];
                                    default: w_code[2] <= wd[0];
                                endcase
                                w_touch <= 1'b1;
                            end else
                                meta_lo[wa[3:0]] <= wd[0];
                        A_SET[14:4]:
                            if (wa[3:0] <= 4'd12) p_map[wa[3:0]] <= wd[0];
                        A_BOOT[14:4]:
                            if (wa[3:0] == 4'd0) p_ovl <= wd[0];
                        A_SET2[14:4]:
                            if (wa[3:0] <= 4'd2) p_s2[wa[1:0]] <= wd[0];
                            else if (wa[3:0] == 4'd3) begin
                                if (MS_EN && wd[0]) ms_lock <= 1'b1;
                            end else if (wa[3:0] == 4'd8)
                                xm[4] <= wd[0];                 // bit 8
                            else if (!wa[3])
                                xm[{1'b0, wa[1:0]}] <= wd[0];           // bits 4-7
                        A_MSA[14:4]:
                            lp_a[wa[3:0]] <= wd[0];
                        A_XI[14:4]:
                            case (wa[3:0])
                                4'h2: xi_idle <= 1'b1;
                                4'h3: begin
                                    xi_rset <= 1'b1;
                                    eb      <= 12'h000;
                                end
                                4'h4: xi_ckon <= 1'b1;
                                4'h5: xi_ckof <= 1'b1;
                                4'h7: xi_lrex <= 1'b1;
                                default: ;
                            endcase
                        default: ;
                    endcase
                    wa <= wa + 15'd1;
                    wd <= {1'b0, wd[15:1]};
                    wn <= wn - 5'd1;
                    if (wn == 5'd1) state <= C_WT;
                end

                // one more clock after the last bit's strobe, so a device's
                // registered interrupt request (irqroute) has followed the
                // write before the core can reach its next boundary
                C_WT: state <= C_ACK;

                // load port: the RAM read or write happens in C_MS; the read
                // data is ready in C_MS2
                C_MS: state <= C_MS2;
                C_MS2: begin
                    if (!c_we)
                        c_rdata <= dq_byte ? {8'h00, ms_rdata[15:8]} : ms_rdata;
                    if (!c_we || !dq_byte) lp_a <= lp_a + 16'd2;
                    state <= C_ACK;
                end

                C_DSK: if (dq_ack) begin
                    dq_req <= 1'b0;
                    if (!dq_we)
                        c_rdata <= dq_byte ? {8'h00, dq_rdata[15:8]} : dq_rdata;
                    state  <= C_ACK;
                end

                default: state <= C_IDLE;

                C_ACK: begin
                    state <= C_IDLE;
                    if (w_touch && PERS_OK[w_code]) begin
                        p_code <= w_code;
                        p_map  <= defmap(w_code);
                        p_s2   <= 3'd0;
                    end
                    w_touch <= 1'b0;
                end
            endcase

            if (restart) begin
                a_ovl  <= p_ovl;
                a_code <= p_code;
                a_map  <= p_map;
                a_s2   <= p_s2;
            end

            // error sources win over a clear in the same cycle
            if (err_af)     eb[4]  <= 1'b1;
            if (err_so)     eb[7]  <= 1'b1;
            if (err_map)    eb[11] <= 1'b1;
            if (err_illop)  eb[13] <= 1'b1;
            if (err_privop) eb[14] <= 1'b1;
            if (err_tlto)   eb[15] <= 1'b1;
        end
    end

endmodule

`default_nettype wire
