/* ABOUTME: Hands each sub that has just compiled to Perl, before the peephole optimiser changes its ops. */
/* ABOUTME: PL_peepp belongs to the interpreter, so taking the hook out in one thread leaves the others alone. */
#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

static peep_t original = NULL;

static void rhei_peep(pTHX_ OP *start) {
    CV *callback = get_cv("B::Rhei::_captured", 0);
    int is_sub  = PL_compcv && CvROOT(PL_compcv);
    int is_main = !is_sub && !PL_in_eval;

    PL_peepp = original;    /* what the callback compiles is no part of the program */

    /* A die in the callback would lose errors that wait to be printed. A program with one does not run. */
    if (callback && PL_compcv && !(PL_parser && PL_parser->error_count)) {
        dSP;
        dSAVE_ERRNO;
        ENTER;
        SAVETMPS;
        SAVESPTR(PL_diehook);
        PL_diehook = NULL;
        SAVESPTR(PL_warnhook);
        PL_warnhook = NULL;
        SAVEVPTR(PL_curcop);
        save_scalar(PL_errgv);
        PUSHMARK(SP);
        EXTEND(SP, 2);
        PUSHs(sv_2mortal(newRV_inc((SV *)PL_compcv)));
        PUSHs(newSVpvn_flags(is_sub ? "sub" : is_main ? "main" : "eval", is_sub ? 3 : 4, SVs_TEMP));
        PUTBACK;
        call_sv((SV *)callback, G_VOID | G_DISCARD | G_EVAL);
        FREETMPS;
        LEAVE;
        RESTORE_ERRNO;
    }

    if (!is_main)
        PL_peepp = rhei_peep;
    original(aTHX_ start);
}

MODULE = B::Rhei  PACKAGE = B::Rhei

PROTOTYPES: DISABLE

BOOT:
    if (PL_phase == PERL_PHASE_START && PL_peepp != rhei_peep) {
        if (!original)
            original = PL_peepp;
        PL_peepp = rhei_peep;
    }
