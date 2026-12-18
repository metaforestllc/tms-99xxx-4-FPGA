// core12.vh - 990/12 instruction states of core.v (decision 66, spec §6.7,
// §6.8), also used by the 99115A personality (decision 69, spec §6.9).
// Included in a case on the core's state under the main case's default,
// only when ISA12 != 0: each item is a case branch.
// The decode is in core.v S_DECODE (x12dec); ir2 holds the second word.

            // ---------------- second word arrived ----------------
            S_XW: begin
                ir2 <= mdr;
                if (x99_on && (((x12op == X_AM || x12op == X_SM) && mdr[15:12] != 4'd4) ||
                               ((x12op == X_SLAM || x12op == X_SRAM) &&
                                (mdr[15:12] != 4'd4 || mdr[11:10] != 2'd0)) ||
                               ((x12op == X_TMB || x12op == X_TCMB || x12op == X_TSMB) &&
                                (mdr[15:10] != 6'd0 || mdr[5:4] == 2'd3)))) begin
                    // 99115A: the 99000 forms only (DM §10.5.16, §10.5.17):
                    // 4-byte AM SM SLAM SRAM, bit 0-15 and no autoincrement
                    // for TMB TCMB TSMB. Anything else is MID, with the PC
                    // at the second word (DM §7.3.1); entry >0810 with
                    // the second word in R5, first-word bits in R3.
                    pc    <= pc - 16'd2;
                    mid_go(4'd8, mdr, ir[12:0] & 13'h0033);
                end else
                case (x12op)
                    X_MOVA:                                 // Format 19: xxxx Td D Ts S
                        ea_start(mdr[5:4], mdr[3:0], 1'b0, lds_cur, S_MOVA1);
                    X_SRJ, X_ARJ: begin                     // Format 17: C R D
                        if (mdr[15:12] == 4'd0)
                            reg_read(5'd0, S_RJ1);          // count from R0
                        else begin
                            t1 <= {12'b0, mdr[15:12]};
                            reg_read({1'b0, mdr[11:8]}, S_RJ2);
                        end
                    end
                    X_BLSK: begin                           // Format 8: branch address
                        t2 <= mdr;
                        reg_read({1'b0, ir[3:0]}, S_BK1);
                    end
                    X_TMB, X_TCMB, X_TSMB:                  // Format 14: P Ts S
                        ea_start(mdr[5:4], mdr[3:0], 1'b1, lds_cur, S_TMB1);
                    X_SLSL, X_SLSP:                         // Format 20: C Td D Ts S
                        ea_startn((mdr[5:4] == 2'd3) ? 2'd1 : mdr[5:4], mdr[3:0], 16'd0, lds_cur, S_LS1);
                    X_CS, X_SEQB, X_MOVS, X_MVSR, X_MVSK, X_POPS, X_PSHS,
                    X_SNEB, X_CRC, X_TS:                    // strings: count C or R0
                        reg_read(5'd0, S_SR0);
                    default:                                // multiple precision: counts may come from R0
                        reg_read(5'd0, S_MC1);
                endcase
            end

            // ---------------- LIM ----------------
            S_LIM1: begin
                st[3:0] <= mdr[3:0];
                state   <= S_END;
            end

            // ---------------- MOVA: destination = source address ----------------
            S_MOVA1: begin
                t1 <= ea;
                ea_start(ir2[11:10], ir2[9:6], 1'b0, ldd_cur, S_MOVA2);
            end
            S_MOVA2: alu_go(ALU_MOV, 1'b0, t1, 16'h0000, 4'd0, WB_EA, K_DOP);

            // ---------------- SRJ / ARJ ----------------
            // The register is always written. No jump when the result is
            // zero or the count took it through zero (sim990: SRJ borrows
            // only from a non-zero register).
            S_RJ1: begin
                t1 <= mdr;
                reg_read({1'b0, ir2[11:8]}, S_RJ2);
            end
            S_RJ2: begin
                if (x12op == X_SRJ) begin
                    if (rj_sub != 16'h0000 && !(mdr != 16'h0000 && t1 > mdr))
                        pc <= pc + {{7{ir2[7]}}, ir2[7:0], 1'b0};
                    reg_write({1'b0, ir2[11:8]}, rj_sub, S_END);
                end else begin
                    if (rj_add[15:0] != 16'h0000 && !rj_add[16])
                        pc <= pc + {{7{ir2[7]}}, ir2[7:0], 1'b0};
                    reg_write({1'b0, ir2[11:8]}, rj_add[15:0], S_END);
                end
            end

            // ---------------- BLSK ----------------
            // Push the return address as two bytes at (Rn)-2 (the stack
            // pointer may be odd), then Rn -= 2, PC = the branch address.
            S_BK1: begin
                t1 <= mdr - 16'd2;
                if (!mdr[0])
                    mem_call(1'b1, mdr - 16'd2, pc, K_DOP, curmap, 1'b0, S_BK4);
                else
                    mem_call(1'b0, {mdr[15:1], 1'b0} - 16'd2, 16'h0000, K_DOP, curmap, 1'b0, S_BK2);
            end
            S_BK2:                                          // odd: high byte at (Rn)-2
                mem_call(1'b1, {t1[15:1], 1'b0}, bmerge(mdr, pc[15:8], 1'b1), K_DOP, curmap, 1'b0, S_BK3);
            S_BK3:
                mem_call(1'b0, {t1[15:1], 1'b0} + 16'd2, 16'h0000, K_DOP, curmap, 1'b0, S_BK5);
            S_BK5:                                          // low byte at (Rn)-1
                mem_call(1'b1, {t1[15:1], 1'b0} + 16'd2, bmerge(mdr, pc[7:0], 1'b0), K_DOP, curmap, 1'b0, S_BK4);
            S_BK4: begin
                pc <= {t2[15:1], 1'b0};
                reg_write({1'b0, ir[3:0]}, t1, S_END);
            end

            // ---------------- TMB / TCMB / TSMB ----------------
            // Bit P of the bit string at the source address (bit 0 = MSB of
            // the first byte); P = >3FF takes the position from R0.
            S_TMB1: begin
                if (ir2[15:6] == 10'h3FF)
                    reg_read(5'd0, S_TMB2);
                else begin
                    t1    <= {6'b0, ir2[15:6]};
                    state <= S_TMB3;
                end
            end
            S_TMB2: begin
                t1    <= mdr;
                state <= S_TMB3;
            end
            S_TMB3: begin
                ea    <= ea + {3'b000, t1[15:3]};
                state <= S_TMB4;
            end
            S_TMB4: op_read((x12op == X_TMB) ? K_SOP : K_SOPL, S_TMB5);
            S_TMB5: begin
                st[13] <= |(bsel(mdr, ea[0]) & tmb_mask);
                if (x12op == X_TMB)
                    state <= S_END;
                else begin
                    inh <= 1'b1;                            // interlocked, as ABS
                    op_write(bmerge(mdr, (x12op == X_TCMB) ? (bsel(mdr, ea[0]) & ~tmb_mask)
                                                           : (bsel(mdr, ea[0]) |  tmb_mask), ea[0]),
                             K_SOP, S_END);
                end
            end

            // ---------------- multiple precision (formats 11, 13, 21) ----------------
            // Counts: C (word 2 bits 0-3) or R0 bits 12-15, 0 = 16 bytes; EP's
            // destination count DC (word 1) or R0 bits 4-7; SLAM/SRAM shift
            // count SC (word 2 bits 6-9) or R0 bits 4-7, 0 = no shift.
            S_MC1: if (x12op == X_CR || x12op == X_MM) begin
                // 99115A CR, MM (DM B.4): word 2 Td D Ts S, two-word operands,
                // mode 3 steps 4 (MM's destination 8); bits 0-3 not checked
                // (the 99110A's ROM ignores them)
                msn <= 5'd4;
                mdn <= 5'd4;
                ea_startn(ir2[5:4], ir2[3:0], 16'd4, lds_cur, S_MEA2);
            end else if (mfld) begin
                // Field instructions (formats 15, 16): W (word 1 bits 12-15) or
                // R0 bits 12-15, 0 = 16; P (word 2 bits 0-3) or R0 bits 4-7.
                // Word operands, a word pair when P+W > 16; autoincrement by 2
                // (Asm Ref 3-101, 3-103, 3-225, 3-236).
                mw  <= cnt16(ir[3:0], mdr[3:0]);
                msc <= (ir2[15:12] != 4'd0) ? ir2[15:12] : mdr[11:8];
                msn <= (x12op != X_INSF &&
                        {1'b0, ((ir2[15:12] != 4'd0) ? ir2[15:12] : mdr[11:8])} + cnt16(ir[3:0], mdr[3:0]) > 5'd16)
                       ? 5'd4 : 5'd2;
                mdn <= ({1'b0, ((ir2[15:12] != 4'd0) ? ir2[15:12] : mdr[11:8])} + cnt16(ir[3:0], mdr[3:0]) > 5'd16)
                       ? 5'd4 : 5'd2;
                ea_startn(ir2[5:4], ir2[3:0], 16'd2, lds_cur, S_MEA2);
            end else begin
                msn <= cnt16(ir2[15:12], mdr[3:0]);
                mdn <= (x12op == X_EP) ? cnt16(ir[3:0], mdr[11:8]) : cnt16(ir2[15:12], mdr[3:0]);
                msc <= (ir2[9:6] != 4'd0) ? ir2[9:6] : mdr[11:8];
                // DBC reads twice the count of characters
                ea_startn(ir2[5:4], ir2[3:0], (x12op == X_DBC) ? {10'b0, cnt16(ir2[15:12], mdr[3:0]), 1'b0}
                                                               : {11'b0, cnt16(ir2[15:12], mdr[3:0])},
                          lds_cur, S_MEA2);
            end
            S_MEA2: begin
                msa    <= (x12op == X_CR || x12op == X_MM) ? {ea[15:1], 1'b0} : ea;
                ms_reg <= ea_reg;
                ms_m2  <= ea_m2;
                ms_mm  <= ea_mm;
                case (x12op)
                    X_SLAM, X_SRAM, X_IOF:
                        m_load(1'b0, S_MOP);
                    X_CNTO, X_LTO, X_RTO, X_NRM, X_XV, X_XF: // destination: a word
                        ea_start(ir2[11:10], ir2[9:6], 1'b0, ldd_cur, S_MEA3);
                    X_INSF:
                        ea_startn(ir2[11:10], ir2[9:6], 16'd2, ldd_cur, S_MEA3);
                    X_MM:
                        ea_startn(ir2[11:10], ir2[9:6], 16'd8, ldd_cur, S_MEA3);
                    X_BDC:                                  // BDC writes twice the count
                        ea_startn(ir2[11:10], ir2[9:6], {10'b0, mdn, 1'b0}, ldd_cur, S_MEA3);
                    default:
                        ea_startn(ir2[11:10], ir2[9:6], {11'b0, mdn}, ldd_cur, S_MEA3);
                endcase
            end
            S_MEA3: begin
                mda    <= (x12op == X_CR || x12op == X_MM) ? {ea[15:1], 1'b0} : ea;
                md_reg <= ea_reg;
                md_m2  <= ea_m2;
                md_mm  <= ea_mm;
                if (x12op == X_EP && msn > mdn) begin
                    st[11] <= 1'b1;                         // EP: destination too short
                    state  <= S_END;
                end else if (x12op == X_AM || x12op == X_SM || x12op == X_ANDM ||
                             x12op == X_CR || x12op == X_MM ||
                             x12op == X_ORM || x12op == X_XORM || x12op == X_SWPM ||
                             x12op == X_INSF)
                    m_load(1'b0, S_MLDB);
                else if (x12op == X_DBC) begin
                    mbb    <= 128'd0;
                    mfound <= 1'b0;                         // a minus sign seen
                    st[11] <= 1'b0;
                    msel   <= 1'b0;
                    mi     <= 5'd0;
                    mk     <= 6'd0;
                    state  <= S_DB1;
                end else
                    m_load(1'b0, S_MOP);
            end
            S_MLDB: m_load(1'b1, S_MOP);

            // Load: sixteen byte steps, the field's bytes then zeros.
            S_MLD: begin
                if (mi == 5'd16)
                    state <= mnext;
                else if (mi < mn)
                    mem_call(1'b0, {madr[15:1], 1'b0}, 16'h0000, mkind, mmap, 1'b0, S_MLD1);
                else begin
                    if (msel) mbb <= {mbb[119:0], 8'h00};
                    else begin
                        mba   <= {mba[119:0], 8'h00};
                        mmask <= {mmask[119:0], 8'h00};
                    end
                    mi <= mi + 5'd1;
                end
            end
            S_MLD1: begin
                if (mpair) begin
                    if (msel) mbb <= {mbb[111:0], mdr};
                    else begin
                        mba   <= {mba[111:0], mdr};
                        mmask <= {mmask[111:0], 16'hFFFF};
                    end
                    mi <= mi + 5'd2;
                end else begin
                    if (msel) mbb <= {mbb[119:0], bsel(mdr, madr[0])};
                    else begin
                        mba   <= {mba[119:0], bsel(mdr, madr[0])};
                        mmask <= {mmask[119:0], 8'hFF};
                    end
                    mi <= mi + 5'd1;
                end
                state <= S_MLD;
            end

            // Store: whole words where the field covers them, else
            // read-modify-write of one byte.
            S_MST: begin
                if (mi == mn)
                    state <= mnext;
                else if (mpair) begin
                    mem_call(1'b1, madr, mtop, mkind, mmap, 1'b0, S_MST);
                    if (msel) mbb <= {mbb[111:0], 16'h0000};
                    else      mba <= {mba[111:0], 16'h0000};
                    mi <= mi + 5'd2;
                end else
                    mem_call(1'b0, {madr[15:1], 1'b0}, 16'h0000, mkind, mmap, 1'b0, S_MST1);
            end
            S_MST1: begin
                mem_call(1'b1, {madr[15:1], 1'b0}, bmerge(mdr, mtop[15:8], madr[0]),
                         mkind, mmap, 1'b0, S_MST);
                if (msel) mbb <= {mbb[119:0], 8'h00};
                else      mba <= {mba[119:0], 8'h00};
                mi <= mi + 5'd1;
            end
            S_MFIN: m_store(1'b1, S_END);                   // SWPM: the second field

            // ---------------- 99115A Macrostore entry (spec §6.10) ----------------
            // The entry-table word; >0000 means no routine: the baseline trap.
            // Then R13-R15 the old WP PC ST, R5 the opcode, R3 the
            // long-distance flags (and two-word bits), R2 the first LDS/LDD's
            // address + 2 when one is active (DM §7.3.1, §8.3).
            S_MSE0: mem_call(1'b0, 16'h0800 + {11'b0, msi, 1'b0}, 16'h0000, K_GM, MAP_MS, 1'b0, S_MSE1);
            S_MSE1: begin
                if (mdr == 16'h0000) begin
                    f_ill <= 1'b1;
                    state <= S_END;
                end else begin
                    t2 <= {mdr[15:1], 1'b0};
                    mem_call(1'b1, 16'h001A, wp, K_WS, MAP_MS, 1'b0, S_MSE2);
                end
            end
            S_MSE2: mem_call(1'b1, 16'h001C, pc, K_WS, MAP_MS, 1'b0, S_MSE3);
            S_MSE3: mem_call(1'b1, 16'h001E, st, K_WS, MAP_MS, 1'b0, S_MSE4);
            S_MSE4: mem_call(1'b1, 16'h000A, msop, K_WS, MAP_MS, 1'b0, S_MSE5);
            S_MSE5: mem_call(1'b1, 16'h0006,
                             {(lds_cur || ldd_cur) ? ldf : 3'b111, msr3},
                             K_WS, MAP_MS, 1'b0, S_MSE6);
            S_MSE6: begin
                if (lds_cur || ldd_cur)
                    mem_call(1'b1, 16'h0004, ld_first + 16'd2, K_WS, MAP_MS, 1'b0, S_MSE7);
                else
                    state <= S_MSE7;
            end
            S_MSE7: begin                                   // ST unchanged; no interrupts
                ms    <= 1'b1;
                wp    <= 16'h0000;
                pc    <= t2;
                ev7ws <= 1'b0;
                ev8ws <= 1'b0;
                state <= S_BOUND;
            end

            // ---------------- EVAD (DM §7.3.3.5, Table 11) ----------------
            // The target word's source field, then its destination field,
            // against the user's WP (R13) and PC (R14), in main memory.
            // R8 = source address, R7 = destination address; *R+: R10 = the
            // source register's address, R9 the destination's. EQ = Ts is 3,
            // L> = Td is not 3. R4 is not used.
            S_EV0: op_read(K_SOP, S_EV1);
            S_EV1: begin
                ir2 <= mdr;
                reg_read(5'd13, S_EV2);
            end
            S_EV2: begin
                t1     <= mdr;
                ev_sel <= 1'b0;
                state  <= S_EVF;
            end
            S_EVF: begin
                case (ev_t)
                    2'd0: begin
                        ev_v  <= ev_ra;
                        state <= S_EVN;
                    end
                    2'd2: reg_read(5'd14, S_EVP);
                    default: mem_call(1'b0, ev_ra, 16'h0000, K_WS, umap, 1'b0, S_EVR);
                endcase
            end
            S_EVR: begin
                ev_v  <= mdr;
                state <= S_EVN;
            end
            S_EVP: begin
                t2 <= mdr;
                mem_call(1'b0, mdr, 16'h0000, K_IOP, umap, 1'b0, S_EVP2);
            end
            S_EVP2: begin
                ev_x <= mdr;
                reg_write(5'd14, t2 + 16'd2, S_EVP3);
            end
            S_EVP3: begin
                if (ev_r == 4'd0) begin
                    ev_v  <= ev_x;
                    state <= S_EVN;
                end else
                    mem_call(1'b0, ev_ra, 16'h0000, K_WS, umap, 1'b0, S_EVP4);
            end
            S_EVP4: begin
                ev_v  <= ev_x + mdr;
                state <= S_EVN;
            end
            S_EVN: begin
                if (!ev_sel) begin
                    ev_sa  <= ev_v;
                    ev_sra <= ev_ra;
                    ev_sel <= 1'b1;
                    state  <= S_EVF;
                end else
                    reg_write(5'd8, ev_sa, S_EVW1);
            end
            S_EVW1: reg_write(5'd7, ev_v, S_EVW2);
            S_EVW2: begin
                if (ir2[5:4] == 2'd3)
                    reg_write(5'd10, ev_sra, S_EVW3);
                else
                    state <= S_EVW3;
            end
            S_EVW3: begin
                if (ir2[11:10] == 2'd3)
                    reg_write(5'd9, ev_ra, S_EVW4);
                else
                    state <= S_EVW4;
            end
            S_EVW4: begin
                st[13] <= (ir2[5:4] == 2'd3);
                st[15] <= (ir2[11:10] != 2'd3);
                ev8ws  <= (ir2[5:4] == 2'd0);
                ev7ws  <= (ir2[11:10] == 2'd0);
                state  <= S_END;
            end

            // Word step (spec §17.36): the low words of mba and mbb, then rotate
            // both right by a word (BDC: the result goes to mba, else to mbb).
            // The eighth step has the top words: the status.
            S_MW: begin
                mcy  <= mw_s[16];
                mnz  <= mw_nz;
                mgt  <= mw_gt;
                mcnt <= mcnt + 8'd1;
                if (x12op == X_BDC)
                    mba <= {mw_r, mba[127:16]};
                else begin
                    mba <= {mw_a, mba[127:16]};
                    mbb <= {mw_r, mbb[127:16]};
                end
                if (mcnt[2:0] == 3'd7) begin
                    case (x12op)
                        X_AM: st[15:11] <= {mw_nz, mw_nz && !mw_r[15], !mw_nz, mw_s[16],
                                            (mw_a[15] == mw_b[15]) && (mw_r[15] != mw_b[15])};
                        X_SM: st[15:11] <= {mw_nz, mw_nz && !mw_r[15], !mw_nz, mw_s[16],
                                            (mw_a[15] != mw_b[15]) && (mw_r[15] != mw_b[15])};
                        X_ANDM, X_ORM, X_XORM:
                              st[15:13] <= {mw_nz, mw_nz && !mw_r[15], !mw_nz};
                        // the new source (old destination) against the new destination
                        X_SWPM: st[15:13] <= {mw_gt, mw_gts, !mw_nz};
                        default: ;
                    endcase
                    state <= S_MW2;
                end
            end
            S_MW2: begin
                mcnt <= 8'd0;
                case (x12op)
                    X_SWPM: begin
                        mba <= mbb;
                        mbb <= mba;
                        m_store(1'b0, S_MFIN);
                    end
                    X_BDC, X_DBC:
                        state <= S_MSER;
                    default:
                        m_store(1'b1, S_END);
                endcase
            end

            // Floating point (spec §6.8). Format 6: the operand's address
            // is in ea (aligned to a word, as sim990 reads it); load the
            // operand into mba, then the FPA into mbb.
            S_FP1: begin
                msa    <= {ea[15:1], 1'b0};
                ms_reg <= ea_reg;
                ms_m2  <= ea_m2;
                ms_mm  <= ea_mm;
                msn    <= fp_cir ? 5'd2 : fp_dbl ? 5'd8 : 5'd4;
                mda    <= wp;
                md_reg <= 1'b1;
                md_m2  <= 1'b0;
                mdn    <= fp_dbl ? 5'd8 : 5'd4;
                if (fp_str)
                    m_load(1'b1, S_FP3);                    // STR STD: the FPA only
                else
                    m_load(1'b0, S_FP2);
            end
            S_FP2: m_load(1'b1, S_FP3);
            S_FP3: begin
                fp_start <= 1'b1;
                state    <= S_FP4;
            end
            // The status: the result compared with zero; C and OV as the
            // Asm Ref gives them, which for the conversions is not sim990
            // (spec §13.4). Then the result: STR STD to the operand, the
            // rest to the FPA (CRI CDI: R0; CRE CDE: R0-R1).
            S_FP4: if (fp_done) begin
                st[15:13] <= {fp_lgt, fp_agt, fp_eq};
                if (fp_rom) begin                           // 99115A: the ROM's (decision 88)
                    if (fp_rop[3:1] != 3'b011)
                        st[12:11] <= {fp_c, fp_ov};         // not LR STR NEGR
                end
                else if (fp_f6 ? (ir[8:6] == 3'd1 || ir[8:6] == 3'd3 ||
                             ir[8:6] == 3'd4 || ir[8:6] == 3'd5) : 1'b0)
                    st[12:11] <= {fp_c, fp_ov};             // AR SR MR DR, AD SD MD DD
                else if (fp_cir || (!fp_f6 && ir[2:1] == 2'd3))
                    st[12:11] <= x99_on ? 2'b10 : 2'b00;    // CIR CID CER CED: reset;
                                                            // 99115A: C set (decision 70)
                else if (!fp_f6 && !ir[1])
                    st[12:11] <= {!x99_on || fp_ov, fp_ov}; // CRI CDI CRE CDE: C set;
                                                            // 99115A: C, OV out of range
                if (fp_str) begin
                    mba[127:64] <= fp_r;
                    m_store(1'b0, S_END);
                end else begin
                    mbb[127:64] <= fp_r;
                    if (!fp_f6 && ir[2:1] == 2'd0)
                        mdn <= fp_rom ? 5'd4 : 5'd2;        // CRI CDI; 99115A CRI: R0-R1
                    else if (!fp_f6 && ir[2:1] == 2'd2)
                        mdn <= 5'd4;                        // CRE CDE
                    m_store(1'b1, S_END);
                end
            end

            // 99115A CR (decision 70): L> if the difference is not 0, A> if
            // (SA) > (DA), EQ if equal; C and OV reset. fpu.v (rom = 1) gives the
            // ROM's aligned SA - DA (decision 88): its status is CR's.
            S_CR1: if (fp_done) begin
                st[15:11] <= {fp_lgt, fp_agt, fp_eq, 2'b00};
                state     <= S_END;
            end
            // 99115A MM (DM B.4.3): 32 x 32 unsigned multiply, one bit a
            // clock: mbb[127:96] the high half, mbb[95:64] the multiplier
            // giving way to the low half. Status: EQ if the product is 0.
            S_MM1: if (mcnt == 8'd32) begin
                st[15:11] <= {2'b00, mbb[127:64] == 64'd0, 2'b00};
                mdn       <= 5'd8;
                m_store(1'b1, S_END);
            end else begin
                mbb[127:64] <= {mm_sum, mbb[95:65]};
                mcnt        <= mcnt + 8'd1;
            end

            // Operation on the loaded fields.
            S_MOP: begin
                mcnt   <= 8'd0;
                mval   <= 8'd0;
                mfound <= 1'b0;
                mcy    <= m_inv;                            // word step: SM, BDC carry in
                mk     <= 6'd0;                             // BDC: digit step
                mnz    <= 1'b0;
                mgt    <= 1'b0;
                case (x12op)
                    X_CR: begin                             // the FPU: DA - SA
                        fp_start <= 1'b1;
                        state    <= S_CR1;
                    end
                    X_MM: begin                             // {high, multiplier}
                        mbb[127:64] <= {32'd0, mbb[127:96]};
                        state       <= S_MM1;
                    end
                    X_AM, X_SM, X_ANDM, X_ORM, X_XORM, X_SWPM:
                        state <= S_MW;                      // word steps, then S_MW2
                    X_EP: begin
                        mcnt  <= {3'b0, mdn - msn};         // bytes of sign extension
                        state <= S_MSER;
                    end
                    X_INSF: begin
                        mfs   <= mba[127:112];              // the source word
                        state <= S_MSER;
                    end
                    X_BDC: begin
                        st[15:13] <= cmpz(mba);
                        mfound    <= mba[127];              // negative: the magnitude
                        mbcd      <= 156'd0;                // (left-aligned, so it is
                        state     <= mba[127] ? S_MW : S_MSER;  // too) by word steps
                    end
                    default: begin                          // serial: SLAM SRAM CNTO LTO RTO NRM
                        if (x12op == X_SLAM || x12op == X_SRAM)
                            st[12:11] <= (x12op == X_SLAM) ? 2'b00 : {1'b0, st[11]};
                        state <= S_MSER;
                    end
                endcase
            end

            // Serial steps, one bit (or for EP one byte) per clock.
            S_MSER: begin
                case (x12op)
                    X_SLAM: begin
                        if (mcnt[3:0] == msc) begin
                            st[15:13] <= cmpz(mba);
                            m_store(1'b0, S_END);
                        end else begin
                            st[12] <= mba[127];             // last bit shifted out
                            if (mba[126] != mba[127])
                                st[11] <= 1'b1;             // the sign changed
                            mba  <= {mba[126:0], 1'b0};
                            mcnt <= mcnt + 8'd1;
                        end
                    end
                    X_SRAM: begin
                        if (mcnt[3:0] == msc) begin
                            st[15:13] <= cmpz(mba);
                            m_store(1'b0, S_END);
                        end else begin
                            st[12] <= |(mba & mlsb);
                            mba  <= {mba[127], mba[127:1]} & mmask;
                            mcnt <= mcnt + 8'd1;
                        end
                    end
                    X_NRM: begin
                        // shift left until the two leftmost bits differ; C is the
                        // resulting sign (Asm Ref 3-159)
                        if (mba == 128'd0 || mba[127] != mba[126]) begin
                            st[15:12] <= {cmpz(mba), mba[127]};
                            m_store(1'b0, S_MWD);
                        end else begin
                            mba  <= {mba[126:0], 1'b0};
                            mval <= mval + 8'd1;
                        end
                    end
                    X_EP: begin
                        if (mcnt == 8'd0) begin
                            st[15:13] <= cmpz(mba);         // sim990
                            st[11]    <= 1'b0;
                            mbb       <= mba;
                            m_store(1'b1, S_END);
                        end else begin
                            mba  <= {{8{mba[127]}}, mba[127:8]};
                            mcnt <= mcnt - 8'd1;
                        end
                    end
                    X_XV, X_XF: begin
                        // shift the field out of the left of the window into
                        // mfs, the first field bit giving the fill
                        if (mcnt[5:0] == mfend) begin
                            st[15:13] <= {|mfs, (|mfs) & ~mfs[15], ~|mfs};
                            op_write(mfs, K_DOP, S_END);    // ea: the destination
                        end else begin
                            if (mcnt[5:0] == {2'b0, msc})
                                mfs <= {{15{(x12op == X_XV) & mba[127]}}, mba[127]};
                            else if (mfin)
                                mfs <= {mfs[14:0], mba[127]};
                            mba  <= {mba[126:0], 1'b0};
                            mcnt <= mcnt + 8'd1;
                        end
                    end
                    X_INSF: begin
                        if (!mfound) begin
                            // left-align the source's low W bits in mfs; the
                            // status compares them as a field (Asm Ref 3-102)
                            if (mcnt[4:0] == 5'd16 - mw) begin
                                st[15:13] <= {|mfs, (|mfs) & ~mfs[15], ~|mfs};
                                mfound    <= 1'b1;
                                mcnt      <= 8'd0;
                            end else begin
                                mfs  <= {mfs[14:0], 1'b0};
                                mcnt <= mcnt + 8'd1;
                            end
                        end else if (mcnt == 8'd32)
                            m_store(1'b1, S_END);
                        else begin
                            // rotate the destination window, replacing the field
                            mbb[127:96] <= {mbb[126:96], mfin ? mfs[15] : mbb[127]};
                            if (mfin) mfs <= {mfs[14:0], 1'b0};
                            mcnt <= mcnt + 8'd1;
                        end
                    end
                    X_BDC: begin
                        // double dabble over the field's 8*count bits
                        if (mcnt == {msn, 3'b000}) begin
                            msel  <= 1'b1;
                            mi    <= mdn + mdn - 5'd1;      // the last character
                            mk    <= 6'd0;
                            state <= S_BD2;
                        end else begin
                            // a source bit: 39 digit steps, low digit first
                            mbcd <= {mbd_a3[2:0], mbd_cin, mbcd[155:4]};
                            mcy  <= mbd_a3[3];
                            if (mk == 6'd38) begin
                                mk   <= 6'd0;
                                mba  <= {mba[126:0], 1'b0};
                                mcnt <= mcnt + 8'd1;
                            end else
                                mk <= mk + 6'd1;
                        end
                    end
                    X_DBC: begin
                        // left-align the count's bytes of the result
                        if (mcnt[4:0] == 5'd16 - mdn) begin
                            st[15:13] <= cmpz(mbb);
                            m_store(1'b1, S_END);
                        end else begin
                            mbb  <= {mbb[119:0], 8'h00};
                            mcnt <= mcnt + 8'd1;
                        end
                    end
                    X_IOF: begin
                        // first rotation collects the field, the second puts it
                        // back from its last bit
                        if (mcnt == 8'd32 && mfound)
                            m_store(1'b0, S_END);
                        else if (mcnt == 8'd32) begin
                            mfound <= 1'b1;
                            mcnt   <= 8'd0;
                        end else begin
                            if (!mfound) begin
                                mba[127:96] <= {mba[126:96], mba[127]};
                                if (mfin) mfs <= {mfs[14:0], mba[127]};
                            end else begin
                                mba[127:96] <= {mba[126:96], mfin ? mfs[0] : mba[127]};
                                if (mfin) mfs <= {1'b0, mfs[15:1]};
                            end
                            mcnt <= mcnt + 8'd1;
                        end
                    end
                    default: begin                          // CNTO LTO RTO: positions from the left, from 0
                        if (mcnt == {msn, 3'b000}) begin
                            st[13] <= !mfound;
                            if (mfound) state <= S_MWD;
                            else        state <= S_END;     // nothing added
                        end else begin
                            if (mba[127]) begin
                                mfound <= 1'b1;
                                if (x12op == X_CNTO)  mval <= mval + 8'd1;
                                else if (x12op == X_RTO || !mfound) mval <= mcnt;
                            end
                            mba  <= {mba[126:0], 1'b0};
                            mcnt <= mcnt + 8'd1;
                        end
                    end
                endcase
            end

            // Add mval to the destination word (CNTO LTO RTO NRM); ea is still
            // the destination operand.
            S_MWD:  op_read(K_DOP, S_MWD1);
            S_MWD1: op_write(mdr + {8'b0, mval}, K_DOP, S_END);

            // ---------------- BDC: characters from the right ----------------
            // The sign, then the digits from the units up, blanks for leading
            // zeros (Asm Ref 3-47). OV if digits remain that did not fit.
            S_BD2: begin
                if (mk == {mdn, 1'b0}) begin
                    st[11] <= |mbcd;
                    state  <= S_END;
                end else
                    mem_call(1'b0, {mbd_adr[15:1], 1'b0}, 16'h0000, mkind, mmap, 1'b0, S_BD3);
            end
            S_BD3: begin
                mem_call(1'b1, {mbd_adr[15:1], 1'b0},
                         bmerge(mdr, (mk == 6'd0) ? (mfound ? 8'h2D : 8'h2B) :
                                     (mk == 6'd1 || mbcd != 156'd0) ? {4'h3, mbcd[3:0]} : 8'h20,
                                mbd_adr[0]),
                         mkind, mmap, 1'b0, S_BD2);
                if (mk != 6'd0) mbcd <= {4'h0, mbcd[155:4]};
                mi <= mi - 5'd1;
                mk <= mk + 6'd1;
            end

            // ---------------- DBC: characters from the left ----------------
            // Digits accumulate; a minus anywhere makes the result negative;
            // blanks and plus are skipped; anything else sets OV and is
            // skipped (Asm Ref 3-81).
            S_DB1: begin
                if (mk == {msn, 1'b0})
                    state <= S_DB3;
                else
                    mem_call(1'b0, {madr[15:1], 1'b0}, 16'h0000, mkind, mmap, 1'b0, S_DB2);
            end
            S_DB2: begin
                if (mdr_ch >= 8'h30 && mdr_ch <= 8'h39)
                    mbb <= m_dec;
                else if (mdr_ch == 8'h2D)
                    mfound <= 1'b1;
                else if (mdr_ch != 8'h2B && mdr_ch != 8'h20)
                    st[11] <= 1'b1;
                mi    <= mi + 5'd1;
                mk    <= mk + 6'd1;
                state <= S_DB1;
            end
            S_DB3: begin                                    // negative: 0 - mbb by word steps
                mcnt  <= 8'd0;
                mcy   <= 1'b1;
                mnz   <= 1'b0;
                state <= mfound ? S_MW : S_MSER;
            end

            // ---------------- strings (format 12) ----------------
            // Word 1: opcode, W = checkpoint register CK. Word 2: C Td D Ts S.
            // Length C, or R0 when C = 0; R0 = >FFFF: a tagged string (its
            // first byte is the length counting itself, 0 = 256). CK + 1 is
            // the first step; CK = -1 starts at the beginning. Mode-3
            // registers are incremented at the end only, so an interrupted
            // instruction re-executes with its operands unchanged.
            S_SR0: begin
                sn      <= (ir2[15:12] != 4'd0) ? {12'b0, ir2[15:12]} : mdr;
                stg     <= (ir2[15:12] == 4'd0) && (mdr == 16'hFFFF);
                sno_inc <= 2'b00;
                sbchk   <= 1'b0;
                slast   <= 8'h00;
                reg_read({1'b0, ir[3:0]}, S_SR1);
            end
            S_SR1: begin
                sck0 <= mdr;
                if (x12op == X_CRC)                         // polynomial in CK + 1
                    reg_read({1'b0, ir[3:0]} + 5'd1, S_SR4);
                else
                    ea_startn((ir2[5:4] == 2'd3) ? 2'd1 : ir2[5:4], ir2[3:0], 16'd0, lds_cur, S_SR2);
            end
            S_SR4: begin
                spoly <= mdr;
                ea_startn((ir2[5:4] == 2'd3) ? 2'd1 : ir2[5:4], ir2[3:0], 16'd0, lds_cur, S_SR2);
            end
            S_SR2: begin
                msa    <= ea;
                ms_reg <= ea_reg;
                ms_m2  <= ea_m2;
                ms_mm  <= ea_mm;
                ea_startn((ir2[11:10] == 2'd3) ? 2'd1 : ir2[11:10], ir2[9:6], 16'd0, ldd_cur, S_SR3);
            end
            S_SR3: begin
                mda    <= ea;
                md_reg <= ea_reg;
                md_m2  <= ea_m2;
                md_mm  <= ea_mm;
                state  <= S_SS0;
            end
            S_SS0: begin
                case (x12op)
                    X_SEQB, X_SNEB:                         // mask byte, data byte
                        s_rd(1'b0, msa, S_SQ0);
                    X_MVSK, X_POPS, X_PSHS:                 // stack descriptor: top, limit, bottom
                        mem_call(1'b0, s_kbase, 16'h0000, s_kind(s_ksel), s_map(s_ksel),
                                 1'b0, S_SK1);
                    X_CRC:                                  // the partial sum
                        mem_call(1'b0, {mda[15:1], 1'b0}, 16'h0000, s_kind(1'b1), s_map(1'b1),
                                 1'b0, S_SCR);
                    default:
                        state <= S_STG;
                endcase
            end
            S_SQ0: begin
                smb <= s_bin;
                s_rd(1'b0, msa + 16'd1, S_SQ1);
            end
            S_SQ1: begin
                sdb   <= s_bin;
                state <= S_STG;
            end
            S_SK1: begin
                stos <= mdr;
                if (s_kt == 2'd0)                           // a register: no limit check
                    state <= S_STG;
                else
                    mem_call(1'b0, s_kbase + 16'd2, 16'h0000, s_kind(s_ksel),
                             s_map(s_ksel), 1'b0, S_SK2);
            end
            S_SK2: begin
                slim <= mdr;
                mem_call(1'b0, s_kbase + 16'd4, 16'h0000, s_kind(s_ksel),
                         s_map(s_ksel), 1'b0, S_SK3);
            end
            S_SK3: begin
                sbot  <= mdr;
                state <= S_STG;
            end
            S_SCR: begin
                scrc  <= mdr;
                state <= S_STG;
            end

            // Tag: the source string's, or the destination's for TS SEQB
            // SNEB; CS reads both.
            S_STG: begin
                if (!stg)
                    state <= S_SGP;
                else case (x12op)
                    X_TS, X_SEQB, X_SNEB: s_rd(1'b1, mda, S_STG1);
                    X_MVSK, X_POPS:       s_rd(1'b0, stos, S_STG1);
                    default:              s_rd(1'b0, msa, S_STG1);
                endcase
            end
            S_STG1: begin
                stag <= s_bin;
                sn   <= s_tagn - 16'd1;
                if (x12op == X_CS)
                    s_rd(1'b1, mda, S_STG2);
                else
                    state <= S_SGP;
            end
            S_STG2: begin
                // CS: unequal tags end the comparison at the tag (CK = 0);
                // re-executed with CK = 0, compare the shorter length.
                if (sck0 == 16'hFFFF && stag != s_bin) begin
                    st[15]  <= ({stag == 8'h00, stag} > {s_bin == 8'h00, s_bin});
                    st[14]  <= ({stag == 8'h00, stag} > {s_bin == 8'h00, s_bin});
                    st[13]  <= 1'b0;
                    sck_out <= 16'h0000;
                    sno_inc <= 2'b11;
                    state   <= S_SCK;
                end else begin
                    if (sck0 == 16'h0000 && s_tagn < {7'b0, stag == 8'h00, stag})
                        sn <= s_tagn - 16'd1;
                    state <= S_SGP;
                end
            end

            // The stack check takes a clock of its own (length, TOS +/- length,
            // compare: too long a path for 120 MHz with the state decision).
            S_SGP: begin
                sovf  <= s_ovf;
                state <= S_SGO;
            end
            // Bases, the stack check, the starting status.
            S_SGO: begin
                ssa <= (x12op == X_MVSK || x12op == X_POPS) ? stos : msa;
                sda <= (x12op == X_PSHS) ? s_dn[15:0] : mda;
                sj  <= s_start;
                sj0 <= s_start;
                if ((x12op == X_MVSK || x12op == X_POPS || x12op == X_PSHS) &&
                    s_kt != 2'd0 && sn != 16'h0000 && sovf) begin
                    st[15:13] <= 3'b000;                    // nothing moved; level 2
                    f_so      <= 1'b1;
                    state     <= S_END;
                end else begin
                    if (x12op == X_CS) begin
                        st[15:14] <= 2'b00;
                        if (sck0 == 16'hFFFF) st[13] <= 1'b1;
                        sbchk <= (sck0 != 16'hFFFF) && !st[13];
                    end else if ((s_move || x12op == X_TS) && sck0 == 16'hFFFF)
                        st[15:13] <= 3'b001;                // nothing non-zero yet
                    if (s_move && stg)                      // the tag moves with the string
                        s_wr(1'b1, (x12op == X_PSHS) ? s_dn[15:0] : mda, stag, S_SL);
                    else
                        state <= S_SL;
                end
            end

            // One step per byte; an interrupt may stop a string of 16 bytes
            // or more between bytes.
            S_SL: begin
                if (sj >= s_end)
                    state <= S_SF;
                else if (s_intok && irq_now)
                    state <= S_SX;
                else case (x12op)
                    X_TS, X_SEQB, X_SNEB: s_rd(1'b1, sda + s_off, S_SB1);
                    default:              s_rd(1'b0, ssa + s_off, S_SB1);
                endcase
            end
            S_SB1: begin
                case (x12op)
                    X_TS:                                   // the table byte
                        s_rd(1'b0, ssa + {8'h00, s_bin}, S_SB2);
                    X_CS: begin
                        sb <= s_bin;
                        s_rd(1'b1, sda + s_off, S_SB2);
                    end
                    X_CRC: begin
                        scrc  <= s_crcn;
                        state <= S_SNX;
                    end
                    X_SEQB: begin
                        slast <= s_m;
                        if (s_m == sdb) begin
                            st[15:13] <= 3'b001;
                            sck_out   <= sj;
                            state     <= S_SCK;
                        end else
                            state <= S_SNX;
                    end
                    X_SNEB: begin
                        if (s_m != sdb) begin
                            st[15]  <= (sdb > s_m);
                            st[14]  <= ($signed(sdb) > $signed(s_m));
                            st[13]  <= 1'b0;
                            sck_out <= sj;
                            state   <= S_SCK;
                        end else
                            state <= S_SNX;
                    end
                    default: begin                          // MOVS MVSR MVSK POPS PSHS
                        st[15:13] <= s_zb;
                        s_wr(1'b1, sda + s_off, s_bin, S_SNX);
                    end
                endcase
            end
            S_SB2: begin
                if (x12op == X_TS) begin
                    st[15:13] <= s_zb;
                    s_wr(1'b1, sda + s_off, s_bin, S_SNX);
                end else if (sb != s_bin) begin             // CS: unequal bytes
                    st[15]  <= (sb > s_bin);
                    st[14]  <= (sbchk || s_first) ? ($signed(sb) > $signed(s_bin)) : (sb > s_bin);
                    st[13]  <= 1'b0;
                    sck_out <= sj;
                    state   <= S_SCK;
                end else
                    state <= S_SNX;
            end
            S_SNX: begin
                sj    <= sj + 16'd1;
                state <= S_SL;
            end
            S_SBW:                                          // byte write: merge into the word read
                mem_call(1'b1, {sadr[15:1], 1'b0}, bmerge(mdr, sbyte, sadr[0]),
                         s_kind(ssel), s_map(ssel), 1'b1, sret);

            // The whole string done.
            S_SF: begin
                sck_out <= 16'hFFFF;
                state   <= S_SCK;
                case (x12op)
                    X_CS:   st[15:13] <= 3'b001;
                    X_SNEB: begin
                        st[15:13] <= 3'b001;
                        if (sn == 16'h0000) sno_inc[1] <= 1'b1;
                    end
                    X_SEQB: begin
                        if (sn == 16'h0000) begin
                            st[15:13]  <= 3'b000;
                            sno_inc[1] <= 1'b1;
                        end else begin                      // compared with the last byte
                            st[15] <= (sdb > slast);
                            st[14] <= ($signed(sdb) > $signed(slast));
                            st[13] <= 1'b0;
                        end
                    end
                    X_CRC: begin
                        st[13] <= (scrc == 16'h0000);
                        mem_call(1'b1, {mda[15:1], 1'b0}, scrc, s_kind(1'b1), s_map(1'b1),
                                 1'b0, S_SCK);
                    end
                    default: begin                          // moves, TS
                        if (sn == 16'h0000) begin
                            st[15:13] <= 3'b000;
                            if (x12op == X_TS) sno_inc <= 2'b11;
                        end
                        if (x12op == X_POPS)
                            mem_call(1'b1, {msa[15:1], 1'b0}, s_up[15:0], s_kind(1'b0), s_map(1'b0),
                                     1'b0, S_SCK);
                        else if (x12op == X_PSHS)
                            mem_call(1'b1, {mda[15:1], 1'b0}, s_dn[15:0], s_kind(1'b1), s_map(1'b1),
                                     1'b0, S_SCK);
                    end
                endcase
            end

            // Interrupted: CK = the last step done, ST holds the status so
            // far, CRC's partial sum is in its destination; the instruction
            // runs again after the interrupt (from its LDS/LDD prefix, s_rpc).
            S_SX: begin
                pc      <= s_rpc;
                sck_out <= sj - 16'd1;
                sno_inc <= 2'b11;
                if (x12op == X_CRC)
                    mem_call(1'b1, {mda[15:1], 1'b0}, scrc, s_kind(1'b1), s_map(1'b1), 1'b0, S_SCK);
                else
                    state <= S_SCK;
            end

            S_SCK: reg_write({1'b0, ir[3:0]}, sck_out, S_SI0);
            S_SI0: begin
                if (ir2[5:4] == 2'd3 && !sno_inc[0])
                    reg_read({1'b0, ir2[3:0]}, S_SI1);
                else
                    state <= S_SI2;
            end
            S_SI1: reg_write({1'b0, ir2[3:0]}, mdr + s_incs, S_SI2);
            S_SI2: begin
                if (ir2[11:10] == 2'd3 && !sno_inc[1])
                    reg_read({1'b0, ir2[9:6]}, S_SI3);
                else
                    state <= S_END;
            end
            S_SI3: reg_write({1'b0, ir2[9:6]}, mdr + s_incd, S_END);

            // ---------------- list searches (format 20) ----------------
            // SLSL >0021, SLSP >0022 (privileged). Source: the five-word
            // control block; destination: the node pair (current, previous),
            // also the checkpoint. Follow links from the current node until
            // the masked compare word meets condition C (EQ set) or the link
            // is the terminal value (EQ reset). An interrupt between nodes
            // stores the pair and runs it again (from its prefix). SLSP's nodes
            // are biases: physical address = bias * >20 + displacement.
            S_LS1: begin
                msa    <= ea;
                ms_reg <= ea_reg;
                ms_m2  <= ea_m2;
                ms_mm  <= ea_mm;
                ea_startn((ir2[11:10] == 2'd3) ? 2'd1 : ir2[11:10], ir2[9:6], 16'd0, ldd_cur, S_LS2);
            end
            S_LS2: begin
                mda     <= ea;
                md_reg  <= ea_reg;
                md_m2   <= ea_m2;
                md_mm   <= ea_mm;
                sno_inc <= 2'b00;
                sbchk   <= 1'b0;                            // no node tested yet
                sj      <= 16'd0;
                if (x12op == X_SLSP && user) begin
                    f_priv <= 1'b1;
                    state  <= S_END;
                end else if (ir2[15:12] > 4'd9) begin       // reserved condition
                    f_ill <= 1'b1;
                    state <= S_END;
                end else
                    mem_call(1'b0, sl_src, 16'h0000, s_kind(1'b0), s_map(1'b0), 1'b0, S_LS3);
            end
            S_LS3: begin
                case (sj[2:0])
                    3'd0:    slk  <= mdr[15:1];
                    3'd1:    scd  <= mdr[15:1];
                    3'd2:    stv  <= mdr;
                    3'd3:    stm  <= mdr;
                    3'd4:    stt  <= mdr;
                    3'd5:    stos <= mdr;
                    default: slim <= mdr;
                endcase
                if (sj == 16'd6) begin
                    st[13] <= 1'b0;
                    state  <= S_LS6;
                end else begin
                    sj <= sj + 16'd1;
                    mem_call(1'b0, sl_wa, 16'h0000, s_kind(sj >= 16'd4), s_map(sj >= 16'd4), 1'b0, S_LS3);
                end
            end
            S_LS6: begin                                    // the current node: its compare word
                sj <= 16'd0;
                if (stos == stt)
                    state <= S_LS9;                         // end of the list
                else if (sbchk && irq_now) begin
                    pc      <= s_rpc;
                    sno_inc <= 2'b11;
                    state   <= S_LS9;
                end else if (x12op == X_SLSP) begin
                    m_ph <= sl_pa[20:16];
                    mem_call(1'b0, {sl_pa[15:1], 1'b0}, 16'h0000, K_DOP, 3'd3, 1'b0, S_LS7);
                end else
                    mem_call(1'b0, {sl_la[15:1], 1'b0}, 16'h0000, K_DOP, md_m2 ? 3'd2 : curmap, 1'b0, S_LS7);
            end
            S_LS7: begin
                if (sl_hit) begin
                    st[13] <= 1'b1;
                    state  <= S_LS9;
                end else begin                              // follow the link
                    slim <= stos;
                    if (x12op == X_SLSP) begin
                        m_ph <= sl_pa[20:16];
                        mem_call(1'b0, {sl_pa[15:1], 1'b0}, 16'h0000, K_DOP, 3'd3, 1'b0, S_LS8);
                    end else
                        mem_call(1'b0, {sl_la[15:1], 1'b0}, 16'h0000, K_DOP, md_m2 ? 3'd2 : curmap, 1'b0, S_LS8);
                end
            end
            S_LS8: begin
                stos  <= mdr;
                sbchk <= 1'b1;
                state <= S_LS6;
            end
            S_LS9: begin                                    // store the pair, then autoincrement
                sj <= 16'd1;
                if (sj == 16'd0)
                    mem_call(1'b1, sl_dst, stos, s_kind(1'b1), s_map(1'b1), 1'b0, S_LS9);
                else
                    mem_call(1'b1, sl_dst + 16'd2, slim, s_kind(1'b1), s_map(1'b1), 1'b0, S_SI0);
            end

            // Restartable fault (decision 85): undo the logged autoincrements,
            // newest first (errors ignored), then abandon the instruction;
            // the level-2 trap saves the restart PC set in S_MEM.
            S_UNDO: begin
                if (ul_n == 3'd0) begin
                    undo  <= 1'b0;
                    abort <= 1'b1;
                    state <= S_END;
                end else begin
                    ul_n <= ul_n - 3'd1;
                    mem_call(1'b1, ul_a[{ul_top, 4'd0} +: 16], ul_v[{ul_top, 4'd0} +: 16],
                             K_WS, curmap, 1'b0, S_UNDO);
                end
            end
