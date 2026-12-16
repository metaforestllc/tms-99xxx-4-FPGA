/*
 * fpvec.c - test vectors for rtl/fpu.v from sim990 3.6.0's own floating
 * point (ibmfloat.c, linked unchanged), so the expected results are
 * sim990's bit for bit.
 *
 *   cc -DUNIX -DLINUX -DANSICRT -I$SIM990_SRC fpvec.c $SIM990_SRC/ibmfloat.c
 *   ./fpvec [count] > fpu_vec.txt
 *
 * One line a vector, hex: op dbl a b r status, with the 64-bit layout of
 * fpu.v (a single in bits 63:32; its low half is random here, and the unit
 * must ignore it) and status = L> A> EQ C OV as bits 4..0. Each operation
 * does what sim990's instruction does around the ibm_ call (simfops.c):
 * CRI and CDI keep the low 16 bits with the range check, CRE and CDE the
 * 32 bits, NEGR and NEGD leave a zero alone, and the status compares the
 * result with zero as cmpfloatzero, cmpwordzero and cmplongzero do.
 * Operations are fpu.v's OP_ codes.
 */
#include <stdio.h>
#include <stdlib.h>
#include "simdef.h"
#include "ibmfloat.h"

uint16 statreg;

enum { ADD, SUB, MUL, DIV, FIX16, FIX32, FLT, NEG, LOAD, STORE, NOPS };

static t_uint64 seed = 0x9E3779B97F4A7C15ULL;

static t_uint64 rnd(void)
{
    seed ^= seed << 13;
    seed ^= seed >> 7;
    seed ^= seed << 17;
    return seed;
}

static int rint_(int n) { return (int)(rnd() % (t_uint64)n); }

/* An operand fraction (56 bits): mostly normalized, some with leading
   zero digits, zero, all ones or a single digit. */
static t_uint64 rfrac(void)
{
    t_uint64 f = rnd() & 0x00FFFFFFFFFFFFFFULL;
    switch (rint_(16)) {
    case 0:  return 0;
    case 1:  return 0x00FFFFFFFFFFFFFFULL;
    case 2:  return (t_uint64)(rint_(15) + 1) << (4 * rint_(14));
    case 3: case 4: case 5:
        return f >> (4 * (rint_(13) + 1));
    case 6:  return f & 0x00FFFFFF00000000ULL;
    default: return f | 0x0010000000000000ULL;
    }
}

static int rexp(void)
{
    switch (rint_(8)) {
    case 0:  return rint_(4);
    case 1:  return 124 + rint_(4);
    case 2: case 3: return 56 + rint_(17);
    default: return rint_(128);
    }
}

static t_uint64 mk(int s, int e, t_uint64 f)
{
    return ((t_uint64)(s & 1) << 63) | ((t_uint64)(e & 0x7F) << 56) | (f & 0x00FFFFFFFFFFFFFFULL);
}

static t_uint64 rfloat(void) { return mk(rint_(2), rexp(), rfrac()); }

/* a second operand near the first */
static t_uint64 rnear(t_uint64 a)
{
    int e = (int)((a >> 56) & 0x7F);
    switch (rint_(6)) {
    case 0:  return a;
    case 1:  return a ^ 0x8000000000000000ULL;
    case 2:  return mk(rint_(2), e, rfrac());
    case 3:  return mk(rint_(2), e + rint_(17) - 8, rfrac());
    case 4:  return mk(rint_(2), e + rint_(5) - 2, (a ^ (rnd() & 0xFF)) & 0x00FFFFFFFFFFFFFFULL);
    default: return rfloat();
    }
}

/* a real for the fix operations: exponents around 64-78 */
static t_uint64 rfixin(void)
{
    if (rint_(8) == 0) return rfloat();
    return mk(rint_(2), 60 + rint_(20), rfrac());
}

static t_uint64 rint32(void)
{
    t_uint64 v;
    switch (rint_(8)) {
    case 0:  v = 0; break;
    case 1:  v = 0x80000000ULL; break;
    case 2:  v = 0x7FFFFFFFULL; break;
    case 3:  v = (t_uint64)(uint32)(int32)(int16)rnd(); break;
    default: v = (rnd() & 0xFFFFFFFFULL) >> rint_(32); if (rint_(2)) v = (uint32)-(int32)v;
    }
    return (v << 32) | (rnd() & 0xFFFFFFFFULL);
}

#define LGT 0x8000
#define AGT 0x4000
#define EQ  0x2000
#define CRY 0x1000
#define OVF 0x0800

static void cmpw(uint16 v) { statreg &= ~(LGT|AGT|EQ); if (v) statreg |= LGT; if ((int16)v > 0) statreg |= AGT; if (!v) statreg |= EQ; }
static void cmpl(uint32 v) { statreg &= ~(LGT|AGT|EQ); if (v) statreg |= LGT; if ((int32)v > 0) statreg |= AGT; if (!v) statreg |= EQ; }
static void cmpfs(uint32 v)
{
    uint32 z = 0; int cc = ibm_cmps(&v, &z);
    statreg &= ~(LGT|AGT|EQ);
    if (v) statreg |= LGT;
    if (cc == CC_GT) statreg |= AGT;
    if (cc == CC_EQ) statreg |= EQ;
}
static void cmpfd(t_uint64 v)
{
    t_uint64 z = 0; int cc = ibm_cmpl(&v, &z);
    statreg &= ~(LGT|AGT|EQ);
    if (v) statreg |= LGT;
    if (cc == CC_GT) statreg |= AGT;
    if (cc == CC_EQ) statreg |= EQ;
}

static void one(int op, int dbl, t_uint64 a, t_uint64 b)
{
    t_uint64 r = 0, da = a, db = b;
    uint32 sa = (uint32)(a >> 32), sb = (uint32)(b >> 32), cv;
    statreg = 0;
    switch (op) {
    case ADD: case SUB: case MUL: case DIV:
        if (dbl) {
            if (op == ADD) ibm_addl(&da, &db);
            if (op == SUB) ibm_subl(&da, &db);
            if (op == MUL) ibm_mpyl(&da, &db);
            if (op == DIV) ibm_divl(&da, &db);
            r = da; cmpfd(da);
        } else {
            if (op == ADD) ibm_adds(&sa, &sb);
            if (op == SUB) ibm_subs(&sa, &sb);
            if (op == MUL) ibm_mpys(&sa, &sb);
            if (op == DIV) ibm_divs(&sa, &sb);
            r = (t_uint64)sa << 32; cmpfs(sa);
        }
        break;
    case FIX16:
        statreg &= ~(CRY|OVF);
        cv = dbl ? ibm_fixl(&da, 0) : ibm_fixs(&sa, 0);
        if ((int32)cv > 32767 || (int32)cv < -32768) statreg |= CRY|OVF;
        cv &= 0xFFFF;
        r = (t_uint64)cv << 48; cmpw((uint16)cv);
        break;
    case FIX32:
        statreg &= ~(CRY|OVF);
        cv = dbl ? ibm_fixl(&da, 1) : ibm_fixs(&sa, 1);
        r = (t_uint64)cv << 32; cmpl(cv);
        break;
    case FLT:
        if (dbl) { ibm_fltl(&da, (int32)sb); r = da; cmpfd(da); }
        else     { ibm_flts(&sa, (int32)sb); r = (t_uint64)sa << 32; cmpfs(sa); }
        break;
    case NEG:
        if (dbl) { if (da) ibm_negl(&da); r = da; cmpfd(da); }
        else     { if (sa) ibm_negs(&sa); r = (t_uint64)sa << 32; cmpfs(sa); }
        break;
    case LOAD:
        if (dbl) { r = b; cmpfd(b); } else { r = (t_uint64)sb << 32; cmpfs(sb); }
        break;
    default:
        if (dbl) { r = a; cmpfd(a); } else { r = (t_uint64)sa << 32; cmpfs(sa); }
        break;
    }
    printf("%x %x %016llx %016llx %016llx %02x\n", op, dbl,
           (unsigned long long)a, (unsigned long long)b, (unsigned long long)r,
           ((statreg >> 11) & 0x1F));
}

/* the Asm Ref's examples (2270509-9701A, chapter 3) */
static void examples(void)
{
    one(ADD, 0, 0x4030000000000000ULL, 0x3EA0000000000000ULL);
    one(ADD, 1, 0x3F400770AB000000ULL, 0x402000000A000000ULL);
    one(DIV, 0, 0x4226000000000000ULL, 0x4234000000000000ULL);
    one(MUL, 0, 0x4226000000000000ULL, 0x4234000000000000ULL);
    one(MUL, 1, 0x4226000000000000ULL, 0x4234000000000000ULL);
    one(FLT, 0, 0, 0x00001BFF00000000ULL);
    one(FLT, 0, 0, 0x0000030A00000000ULL);
    one(FIX32, 0, 0x4130A00000000000ULL, 0);
    one(FIX16, 0, 0x4230A00000000000ULL, 0);
    one(FIX16, 1, 0x4230A00000000000ULL, 0);
    one(NEG, 0, 0x40BB13B100000000ULL, 0);
}

int main(int argc, char **argv)
{
    int n = argc > 1 ? atoi(argv[1]) : 4000;
    int i, op, dbl;
    t_uint64 a;

    examples();
    /* operation and precision drawn afresh for each vector, so each
       follows a different one */
    for (i = 0; i < n * NOPS * 2; i++) {
                op  = rint_(NOPS);
                dbl = rint_(2);
                switch (op) {
                case FIX16: case FIX32: one(op, dbl, rfixin(), rnd()); break;
                case FLT:   one(op, dbl, rnd(), rint32()); break;
                case NEG: case STORE:
                    a = rint_(16) ? rfloat() : (rint_(2) ? 0 : mk(0, 0, 0) | (rnd() & (dbl ? 0 : 0xFFFFFFFFULL)));
                    one(op, dbl, a, rnd());
                    break;
                default:
                    a = rfloat();
                    one(op, dbl, a, rnd() & 1 ? rnear(a) : rfloat());
                }
    }
    return 0;
}
