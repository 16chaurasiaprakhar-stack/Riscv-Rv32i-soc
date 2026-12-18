#ifndef _COMPLIANCE_MODEL_H
#define _COMPLIANCE_MODEL_H

#define RVMODEL_DATA_SECTION \
    .pushsection .tohost,"aw",@progbits; \
    .align 4; .global tohost; tohost: .word 0; .word 0; \
    .align 4; .global fromhost; fromhost: .word 0; .word 0; \
    .popsection;

#define RVMODEL_BOOT

#define RVMODEL_HALT \
    li x1, 1; \
    la t5, tohost; \
    sw x1, 0(t5); \
1:  j 1b;

#define RVMODEL_DATA_BEGIN \
    RVMODEL_DATA_SECTION \
    .align 4; \
    .global begin_signature; begin_signature:

#define RVMODEL_DATA_END \
    .align 4; \
    .global end_signature; end_signature:

#define RVMODEL_IO_INIT
#define RVMODEL_IO_WRITE_STR(_R, _STR)
#define RVMODEL_IO_CHECK()
#define RVMODEL_IO_ASSERT_GPR_EQ(_S, _R, _I)
#define RVMODEL_IO_ASSERT_SFPR_EQ(_F, _R, _I)
#define RVMODEL_IO_ASSERT_DFPR_EQ(_D, _R, _I)

#define RVMODEL_SET_MSW_INT
#define RVMODEL_CLR_MSW_INT
#define RVMODEL_CLR_MTIMER_INT
#define RVMODEL_CLR_MEXT_INT

#endif // _COMPLIANCE_MODEL_H
