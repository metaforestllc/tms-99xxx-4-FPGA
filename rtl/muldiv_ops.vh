// muldiv_ops.vh - operation codes for muldiv.op.
// Included inside a module body (localparams are module-scoped, so no guard).

localparam [1:0]
    MD_MPY  = 2'd0,    // {hi,lo} = dhi * src, unsigned; no status
    MD_DIV  = 2'd1,    // {dhi,dlo} / src, unsigned; OV
    MD_MPYS = 2'd2,    // {hi,lo} = dhi * src, signed; L> A> EQ of the 32-bit product
    MD_DIVS = 2'd3;    // {dhi,dlo} / src, signed; OV, and L> A> EQ of the quotient
