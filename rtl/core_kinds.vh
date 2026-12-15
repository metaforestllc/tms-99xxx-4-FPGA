// core_kinds.vh - memory cycle kinds on core.m_kind (TMS99105A Table 2 names).
// Internal encoding; the external bus interface maps them onto MEM/BST1-3.
// Included inside a module body (localparams are module-scoped, so no guard).

localparam [3:0]
    K_IAQ  = 4'd0,     // instruction fetch
    K_IOP  = 4'd1,     // immediate, second word, symbolic address
    K_SOP  = 4'd2,     // source operand
    K_SOPL = 4'd3,     // source operand, interlocked (ABS read)
    K_DOP  = 4'd4,     // destination operand
    K_WS   = 4'd5,     // workspace register
    K_INTA = 4'd6,     // vector fetch: interrupts, traps, XOP, LOAD
    K_GM   = 4'd7;     // map-file words (LMF, LDS, LDD); cacheable (spec §9.1)
