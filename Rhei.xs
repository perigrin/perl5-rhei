/* ABOUTME: Finds the types in a program from its ops, before it runs, and the
 * values it converts badly. ABOUTME: In order: types, atoms and sets, the copy
 * of the ops, states, items, the rules, calls, the answer, the hook. */
#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#define PERL_EXT /* for the names of the features */
#include "feature.h"
#ifdef I_SYS_RESOURCE
#include <sys/resource.h>
#endif
#ifndef OPpSELF_IN_PAD
#define OPpSELF_IN_PAD 0x40 /* perl.h takes the name away again */
#endif

/* ---- memory: blocks that are given back all at once */

/* all: with those before it */
typedef struct chunk {
    struct chunk *next;
    size_t used, size, all;
} chunk;
#define CHUNK_HEAD ((sizeof(chunk) + 15) & ~(size_t)15)

static void *
take(pTHX_ chunk **pool, size_t size)
{
    chunk *b = *pool;
    size = (size + 7) & ~(size_t)7;
    if (!b || b->used + size > b->size) {
        const size_t want =
            size + CHUNK_HEAD > 65536 ? size + CHUNK_HEAD : 65536;
        b = (chunk *)safecalloc(1, want);
        b->size = want;
        b->all = want + (*pool ? (*pool)->all : 0);
        b->used = CHUNK_HEAD;
        b->next = *pool;
        *pool = b;
    }
    b->used += size;
    return (char *)b + b->used - size;
}
#define TAKE(pool, n, type) ((type *)take(aTHX_(pool), (n) * sizeof(type)))

/* Gives back all scratch that was taken since. (take gives empty memory.) */
#define roll_back(r, top, from) give_since(&(r)->scratch, top, from)
static void
give_since(chunk **pool, chunk *top, size_t used)
{
    while (*pool != top) {
        chunk *b = *pool;
        *pool = b->next;
        Safefree(b);
    }
    if (top) {
        Zero((char *)top + used, top->used - used, char);
        top->used = used;
    }
}

/* Gives back what was taken last. */
static void
untake(chunk *b, void *last)
{
    const size_t size = (char *)b + b->used - (char *)last;
    Zero(last, size, char);
    b->used -= size;
}

static void
give_back(chunk **pool)
{
    while (*pool) {
        chunk *b = *pool;
        *pool = b->next;
        Safefree(b);
    }
}

/* ---- types: a set of members, a bit to each. A join is a union.
 * Two members are kept apart that a person sees as one: UNSET is an undef that
 * the program itself wrote, and WORD a string in the program that is no
 * number. The answer tells them from an undef or a string of which less is
 * known. */

typedef U32 type_t;
enum {
    UNDEF = 1 << 0,
    UNSET = 1 << 1,
    TRUE_ = 1 << 2,
    FALSE_ = 1 << 3,
    INT = 1 << 4,
    NUM = 1 << 5,
    INF_ = 1 << 6,
    NAN_ = 1 << 7,
    WORD = 1 << 8,
    STR = 1 << 9,
    DUAL = 1 << 10,
    GLOB = 1 << 11,
    REF_ = 1
        << 12, /* a reference to one of the things in the set of the value */
    WILD = 1 << 13,   /* a reference to nobody knows what */
    LISTED = 1 << 14, /* the set of the value has each string and number that
                         it may be */
    CLEAN = 1 << 15,  /* what is STR in it reads as a number: a test said so.
                         Only a hint, as a value may lose it */
    /* what a reference is, when it is looked at: */
    AREF = 1 << 16,
    HREF = 1 << 17,
    CREF = 1 << 18,
    SREF = 1 << 19,
    GREF = 1 << 20,
    AOBJ = 1 << 21,
    HOBJ = 1 << 22,
    OBJ = 1 << 23,
    QR_ = 1 << 24 /* what qr gives: an object that may be used as a string */
};
#define NONE 0
#define UNDEFS (UNDEF | UNSET)
#define PLAIN (AREF | HREF | CREF | SREF | GREF)
#define OBJECT (AOBJ | HOBJ | OBJ | QR_)
#define KNOWN (PLAIN | OBJECT)
#define REFS (REF_ | WILD | KNOWN)
#define WHOLE (TRUE_ | FALSE_ | INT) /* a whole number, however large */
#define BOOL_ (TRUE_ | FALSE_)
#define FLOAT (NUM | INF_ | NAN_)
#define NUMBER (WHOLE | FLOAT)
#define TEXTS \
    (NUMBER | WORD | STR | DUAL | GLOB) /* all but undef and references */
#define ANY                    \
    (UNDEF | STR | DUAL | GLOB \
     | WILD) /* each other member is under one of these */

/* What is left where a test of the value holds, and where it fails. An object
 * with overloading stops the check. */
#define IF_TRUE (~(type_t)(UNDEFS | FALSE_))
#define IF_FALSE (~(type_t)(TRUE_ | INF_ | NAN_ | REFS))

static SV *
show(pTHX_ type_t t)
{
    static const struct {
        type_t bit;
        const char *name;
    } NAMES[] = {{AREF, "ArrayRef"},
                 {OBJ, "Blessed[Ref]"},
                 {AOBJ, "Blessed[Ref[Array]]"},
                 {HOBJ, "Blessed[Ref[Hash]]"},
                 {CREF, "CodeRef"},
                 {DUAL, "DualVar"},
                 {FALSE_, "False"},
                 {GLOB, "Glob"},
                 {GREF, "GlobRef"},
                 {HREF, "HashRef"},
                 {INF_, "Inf"},
                 {INT, "Int"},
                 {NAN_, "NaN"},
                 {NUM, "Num"},
                 {WILD, "Ref"},
                 {SREF, "ScalarRef"},
                 {STR, "Str"},
                 {TRUE_, "True"},
                 {UNDEF, "Undef"}};
    SV *out = newSVpvs_flags("", SVs_TEMP);
    unsigned i;
    t &= ~(LISTED | CLEAN | REF_);
    if (t & UNSET)
        t |= UNDEF;
    if (t & WORD)
        t |= STR;
    if (t & QR_)
        t = (t & ~QR_) | OBJ;
    if ((t & ANY) == ANY)
        return newSVpvs_flags("Scalar", SVs_TEMP);
    if (!t)
        return newSVpvs_flags("None", SVs_TEMP);
    /* a member under another is not shown */
    if (t & STR)
        t &= ~(FLOAT | INT | TRUE_);
    if (t & NUM)
        t &= ~(INT | TRUE_);
    if (t & INT)
        t &= ~TRUE_;
    if (t & DUAL)
        t &= ~FALSE_;
    if (t & WILD)
        t &= ~KNOWN;
    if (t & OBJ)
        t &= ~OBJECT | OBJ;
    for (i = 0; i < C_ARRAY_LENGTH(NAMES); i++)
        if (t & NAMES[i].bit)
            Perl_sv_catpvf(aTHX_ out, "%s%s", SvCUR(out) ? " | " : "",
                           NAMES[i].name);
    return out;
}

static type_t
type_of_number(NV n)
{
    return Perl_isnan(n)        ? NAN_
           : Perl_isinf(n)      ? INF_
           : Perl_floor(n) == n ? INT
                                : NUM;
}

/* The number of an SV that has one. SvNV would keep an NV in it. */
#define number_in(sv)                      \
    (SvNOK(sv)    ? SvNVX(sv)              \
     : SvIsUV(sv) ? (NV)SvUVX(sv)          \
                  : (NV)SvIVX(sv))

/* The type of a value that is there now. A string is a number only if it is
 * just what perl prints for that number. */
static type_t
type_of(pTHX_ SV *sv)
{
    STRLEN len;
    const char *pv;
    UV uv;
    int kind;
    SV *number;
    if (!sv || !SvOK(sv))
        return UNDEF;
    if (SvROK(sv))
        return WILD;
    if (isGV_with_GP(sv))
        return GLOB;
    if (SvIsBOOL(sv))
        return SvTRUE_nomg(sv) ? TRUE_ : FALSE_;
    if (!SvPOK(sv))
        return SvNIOK(sv) ? type_of_number(number_in(sv)) : ANY;
    pv = SvPV_nomg(sv, len);
    kind = grok_number(pv, len, &uv);
    if (SvNIOK(sv) && (!kind || number_in(sv) != Atof(pv)))
        return DUAL;
    if (!looks_like_number(sv))
        return WORD;
    if (!kind || kind & (IS_NUMBER_INFINITY | IS_NUMBER_NAN))
        return STR;
    number = sv_newmortal();
    if ((kind & (IS_NUMBER_IN_UV | IS_NUMBER_NOT_INT)) == IS_NUMBER_IN_UV
        && !(kind & IS_NUMBER_NEG))
        sv_setuv(number, uv);
    else if ((kind & (IS_NUMBER_IN_UV | IS_NUMBER_NOT_INT)) == IS_NUMBER_IN_UV
             && uv <= (UV)IV_MAX)
        sv_setiv(number, -(IV)uv);
    else
        sv_setnv(number, Atof(pv));
    return sv_eq(number, sv) ? type_of_number(SvNV_nomg(number)) : STR;
}

/* ---- atoms: a number for each thing that a program may have. One number can
 * stand for many things, if the place that makes them runs more than once. A
 * set of atoms has a number too, so that two sets are the same if their
 * numbers are. */

typedef U32 atom;
typedef U32 set_t; /* 0 is the empty one */
/* NAME: which cells or containers a variable leads to */
enum { CELL = 1, ARRAY, HASH, FIELDS, CODE, GLOB_, TEXT, NAME };
enum {
    BY_VAR = 1,
    BY_OP,
    BY_PART,
    BY_TEXT,
    BY_SUB,
    BY_SV,
    BY_OLD,
    BY_WRITE,
    BY_PIECE,
    BY_LAST,
    BY_MATCH
}; /* what made it. BY_WRITE: an
element that will be there, once an argument that stands for it is written to.
BY_PIECE: a part of the string in a cell, as substr gives to a sub.
BY_MATCH: $1 and so on, whose value is that of the last match */
#define ABSENT 0 /* in a set of cells: there may be none */
#define WORLD                                                                \
    1 /* all that a reference leads to of which nothing is known: a cell, an \
         array and a hash */
#define KEPT                                                                  \
    2 /* a name for what is in use further out, where the state does not show \
         it */
#define MATCHED                                                          \
    3 /* a name for the patterns of which one was the last that matched: \
         ABSENT if none was, WORLD if any */
#define THE_REST                                                             \
    0xFFFFFFFF /* the part of a container whose position or key is not known \
                */

/* touched: when it was last written, in any state. fixed: it may be a
 * constant, and then a write to it dies. */
/* many: it stands for any number of things, so a write to it adds. taken:
 * something else than its own name or container leads to it, on some way.
 * of_sig: a value of %SIG. matches_late: a pattern that code runs which perl
 * calls. made_late: such code made one of them. passed: @_ or a value in it,
 * and nothing that lasts leads there. renamed: a name that such code, or a
 * file it read, made lead somewhere else for good. */
typedef struct {
    U8 how, kind;
    bool many, taken, fixed, deferred, weak, is_stash, shown, of_sig,
        matches_late, passed, leaked, made_late, written, renamed;
    UV touched;
    UV stored; /* when it last got a value, and was not made anew */
    UV a;
    U32 b;
    SV *text;
} atom_t;
/* in order. texts: how many of them are. shown: see show_to_all. fors: some
 * stand for another thing */
typedef struct {
    U32 n, texts;
    const atom *at;
    UV mask; /* see mask_of_atom */
    bool shown, fors;
    /* what blur() and aged_set() gave for it, and in which turn */
    set_t blurred, aged;
    U32 blurred_in, aged_in;
} members;

typedef struct {
    type_t type;
    set_t set;
} value_t;
static const value_t NOTHING_YET;

/* ---- the program. The ops are copied before the peephole optimiser changes
 * them, and perl may free them later. */

/* What a signature asks for. The variables are numbers, or -1 where there is
 * none. */
typedef struct {
    atom name;
    int var;
    bool required;
} named_t;
typedef struct {
    U32 least, n, nnamed;
    int *vars;
    char slurpy;
    int rest;
    named_t *named;
} signature_t;

/* What is known of a pattern before it runs. sure: a bit for each group that
 * takes part in each match. fills: it does not match the empty string. */
typedef struct {
    SV *name;
    U32 n;
    const I32 *at;
} group_name;
/* rx: if it is the same each time */
typedef struct {
    bool known, empty, all, keeps, fills, is_number;
    U32 n, nnames;
    UV sure, digits;
    group_name *names;
    REGEXP *rx;
} pattern;
#define IS_SURE(p, i) ((i) < 64 && (p)->sure >> (i) & 1)

typedef struct op_t {
    struct op_t *first, *sibling;
    /* was: what it was before perl made it null */
    OPCODE type, was;
    U8 flags, private;
    line_t line;
    /* label: of a statement, or where a last, next or redo goes */
    const char *file, *label;
    PADOFFSET targ;
    int var; /* the variable it works on, or -1 */
    /* those of a foreach with several, or $a and $b of a sort */
    int *more, nmore;
    /* of the statement that perl runs then, which gives its line to a wrong
     * call */
    line_t cop_line;
    SV *data;   /* a constant that is a reference */
    SV *callee; /* of a gv: its glob, or the sub itself */
    /* the method that is called, and the class where the search starts if it
     * says so */
    SV *method, *klass;
    HV *stash; /* the package it is in */
    /* found: the method was there on some way */
    bool is_super, found;
    const char *lost; /* and what perl says if not */
    value_t constant;
    /* of a match, a substitution, a qr and a split */
    const pattern *pat;
    set_t matched; /* the patterns that it may have matched */
    bool differs;  /* it says one thing or another */
    /* there is a match in it, but not in a sub that it makes or calls */
    bool has_match;
    bool is_ref;    /* and that is a reference to it */
    bool is_number; /* or that is not written as a string */
    U32 count;      /* and to a list of so many */
    value_t *each;  /* what the first of these are */
    bool is_list;
    bool in_many; /* its sub is made more than once */
    /* what its value may be when an operator takes it */
    type_t has;
    const struct op_t *taker; /* that operator */
    /* what does not fit there, and what may not */
    type_t bad, may;
    /* the strings that were followed as a reference */
    set_t texts;
    line_t says_line; /* or 0, for its own */
    /* what is always wrong here, unless it is */
    const char *says;
    const signature_t *sig;
    /* a test of an || or && whose value is used: known texts tell which way it
     * goes */
    bool in_value;
    /* the exists or the delete of an element, which is a null op then */
    OPCODE asked_by;
    bool asks_number; /* a call of looks_like_number */
    bool is_goto;     /* a return that was `goto &f` */
    bool is_c;        /* a call of a sub that is written in C */
    /* a stringify that was a join of one scalar */
    bool is_join;
    bool fine; /* on some way */
    /* it was a cause, and all of them are wanted */
    bool is_unread;
    bool came; /* it was read apart */
    /* a gv: what its sub does, while a file is compiled */
    const void *calls;
    /* do { } while: the null around the test and the body */
    bool body_first;
    bool asked; /* it is a call that is asked about */
    /* of a multiconcat: the strings before, between and after what it joins */
    SV **between;
    /* of a call: the subs whose parameters its arguments are held to */
    struct sub_t **callees;
    /* held: a bit for each argument that is always one value. given: their
     * number, or ~0 */
    U32 ncallees, held, given;
    /* the sub that it is in, and the same if this reads an argument as it came
     */
    struct sub_t *in, *param_of;
    U32 param;          /* the number of that, + 1 */
    struct read *reads; /* what it was for each call of its sub */
    type_t untold;      /* and for a call that is not known */
    /* of a call: what is wrong with its arguments */
    struct wrong *wrongs;
    U32 turn;
    /* is_sure: whenever its sub runs, it comes here */
    bool is_said, is_sure;
    type_t hush;   /* the warnings that are off here */
    bool is_plain; /* of a multiconcat: "" . $x */
    /* of a constant: 0, 1 or ", which is the empty string */
    char unit;
    bool is_vstring; /* of a constant: v5.44 */
    /* of an operand: 0 + $x, who writes this asks for the conversion */
    bool is_meant;
    /* of an argument: it was a string that no test proved to be a number */
    bool is_doubtful;
    /* an object that comes here once was a reference as the operator wants it
     */
    bool is_led;
    /* the texts that it gave so far, if it joins strings that are known */
    set_t made;
} op_t;

/* What an op of a sub read in one call of it. told: what of that is said
 * there. other: what that call does not give itself */
struct read {
    struct read *next;
    op_t *call;
    type_t has, told, other;
};

typedef struct run run;
typedef struct file file;
typedef struct sub_t {
    struct sub_t *next;
    const OP *root;
    HV *stash;      /* its package */
    bool is_method; /* of a class with fields */
    /* and one that perl makes, for the fields or ADJUST */
    bool is_inner;
    /* full: as perl says it when the arguments are wrong */
    SV *name, *full;
    op_t *tree;
    line_t line; /* its first line, and file */
    const char *file;
    int index;
    /* is_named: another sub calls it by name. is_loose: nothing calls it */
    bool is_main, was_read, is_named, is_loose;
    /* is_done: read with the program. is_phase: perl runs it before the
     * program. any_want: from any context */
    bool is_done, is_phase, any_want;
    /* once it was read too often, one for each context */
    struct run *shared;
    bool by_args;     /* sort gives it its two values in @_ */
    int times;        /* it was read for a call */
    struct summary *told;
    int ntold;
    UV told_at; /* the last news when these were made */
    int nfailed;      /* so often no summary could be made of it */
    run *run;         /* the call of it that is open, or NULL */
    int *sees, nsees; /* the variables of subs around it */
    int *owns, nowns; /* its own */
    /* pairs of a place in its pad and a variable that perl keeps there */
    int *slots, nslots;
    const CV *cv; /* once the program reached it */
    /* it is no part of the program, but what a module or a BEGIN block made */
    bool is_module;
    bool reached;
    SV *cannot; /* why it cannot be read, or NULL */
    /* is_once: for a require. the code of a file outside its subs. is_true:
     * require always gives true for it */
    bool is_file, is_once, is_true;
    /* its name leads to it, while a file is compiled */
    bool is_there;
    /* it is written in C, or there is a rule for it: see call_c */
    bool is_c;
    bool gives_places; /* an lvalue sub */
    /* the file that perl compiled when it made this, or NULL */
    const file *from;
} sub_t;

typedef struct {
    PADNAME *pad; /* the declaration of a lexical, or NULL */
    /* the glob of a package variable, or NULL */
    GV *gv;
    const char *name; /* with its sigil */
    line_t line;      /* where it was first named */
    atom key;         /* what stands for the name in a state */
    atom own;         /* its first cell or container */
    bool perls;       /* perl itself reads or writes it */
    bool is_state;
    /* of a `my sub`: the sub it is in, and its slot there */
    CV *outer;
    PADOFFSET slot;
    SV *sv; /* what it was when the program started */
    /* in_loop: it is made more than once. is_set: it has a value before its
     * `my` */
    bool reached, in_loop, is_set;
    bool of_sub; /* a sub makes it */
    /* its `my` may not run, and then it has what the last call left */
    bool stays;
    /* one sub has it, and each call of that makes it anew */
    bool in_one;
    bool seen; /* a sub in its own sees it */
    /* the program has it by its name, and not only as a part of its glob */
    bool named;
    /* of a sub: what the name led to when the program started */
    set_t first;
    /* it has an argument of its sub, whose number + 1 this is */
    int param;
    /* a ring of variables whose globs were made one, by number + 1, or 0 */
    int twin;
    /* the one sub that has it as its own, by index + 1, or 0 */
    int owner;
} var_t;

/* A file that the program reads when it runs */
struct file {
    struct file *next;
    SV *name;
    /* the context of a `do`, which perl compiles it for, or 0 for a require */
    int want;
    /* IS_USED: a file before it uses it. IS_LOST: perl does not find it, or it
     * does not compile */
    enum { WANTED, IS_READ, IS_USED, IS_LOST } how;
    sub_t *sub;
    /* that of the code that reads it. perl compiles it there */
    HV *package;
    /* it has code there or puts names there, so it is not the same for another
     * package */
    bool in_package;
    /* what perl had in its memory before it was compiled, and after it */
    const struct node *before, *after;
    AV *paths; /* @INC when it was compiled */
    /* what its BEGIN blocks and what they call used: a sigil and the address
     * of the glob, or 'f' and that of a sub */
    HV *touched;
    const char *asked; /* the place that wants it */
    line_t asked_line;
    /* its cell says whether the program has read it */
    op_t flag;
    /* of those with this name, and `loaded` is only for that one: */
    struct file *first;
    /* its cell says what %INC has for it. TRUE: a path. FALSE: nothing. UNDEF:
     * it died */
    op_t loaded;
};

/* perl calls this sub to destroy one of these things. as: the name that
 * AUTOLOAD gets for it, or NULL if it is no AUTOLOAD */
typedef struct call_by_perl {
    struct call_by_perl *next;
    sub_t *sub;
    set_t things;
    bool any;
    SV *as;
} call_by_perl;

typedef struct frame frame;
typedef struct pin pin;
typedef struct teller teller;
typedef struct node node;
typedef struct {
    /* scratch: for the reading of the whole program */
    chunk *memory, *scratch;
    /* see edit_map */
    chunk *edits;
    size_t edits_from;
    /* names of functions whose calls are asked about */
    AV *asked;
    AV *keep; /* what must not be freed yet */
    sub_t *subs, **last_sub;
    /* the subs of modules, by address, until the program reaches them */
    HV *others;
    /* what the program can reach in the memory of perl */
    SV **data;
    U32 ndata, cap_data;
    HV *data_at; /* the atom of each, or 0 */
    /* the names of methods whose subs were reached */
    HV *methods;
    int nsubs;
    sub_t **sub_at; /* by their index */
    sub_t *unseen;  /* stands for the code that nobody can read */
    var_t *vars;
    int nvars, cap;
    HV *var_index;
    SV *gave_up; /* why, or NULL */
    /* or, if all are wanted, each cause so far: the reading goes on after it
     */
    AV *causes;
    /* what is copied is no part of the program */
    bool in_module;
    /* the reading of the program has started */
    bool following;
    /* a limit was reached, so it cannot go on */
    bool over;
    /* so each sub is read by itself, for the causes in it: see read_apart */
    bool apart;
    /* and now one statement of it, with nothing around it */
    bool in_pieces;
    /* what there was then, of which nothing is known */
    const struct node *outside;
    size_t had_scratch, had_memory; /* and how much of the limits was gone */
    UV had_work;
    /* those that the program reads when it runs */
    file *files, **last_file;
    /* and what %INC had before they were read */
    HV *had;
    /* the code of the file that was compiled last */
    sub_t *compiled;
    /* where the contexts of that begin, or -1 */
    I32 compiles;
    PERL_SI *compiles_in;
    /* a file has a name that only the reading of the program can tell */
    bool asks;
    /* and those names, or NULL if there is no other turn */
    AV *wanted;
    int wants; /* the file they go to */
    /* globs whose names were made when the program ran */
    AV *opened;
    HV *in_c; /* the subs with is_c, by address */
    /* a warning may end what runs: some are fatal, or there is a handler */
    bool may_stop;
    U32 turn; /* of blame() */
    /* the warnings that are off in the statement that is copied */
    type_t hush;
    /* the globs with variables that the program has as values */
    set_t gave_globs;
    /* the next call may write to what the sub gives */
    bool places;
    /* a process of its own reads the program */
    bool is_child;
    file *compiling;
    const struct node *start; /* what perl has when the program starts */
    const struct node *begin; /* and what each reading of it starts from */
    /* the scratch up to here has only that */
    chunk *begin_top;
    size_t begin_used;
    /* what is written now is what perl did while it compiled a file */
    bool brings;
    /* the program has %INC or @INC by its name */
    bool names_inc;
    bool writes_files, changes_dir; /* the program has an op for that */
    /* which variables the code has that came with a file: the number of the
     * variable, and the address of the file */
    HV *uses;
    /* atoms and sets */
    atom_t *atoms;
    U32 natoms, cap_atoms, *atom_index, size_atom_index;
    members *sets;
    U32 nsets, cap_sets, *set_index, size_set_index;
    HV *texts;
    struct {
        set_t a, b, both;
    } unions[4096];
    /* the answers of blur() hold as long as no atom comes to stand for many,
     * and those of aged_set() for one thing that grows old */
    U32 many_turn, aging_turn;
    U32 nobjects; /* the atoms of kind FIELDS */
    /* while copying, and while following: */
    const char *file, *label;
    line_t line;
    line_t first_line; /* of the sub that is copied */
    /* of the last statement that is still there */
    line_t cop_line;
    HV *stash; /* and its package */
    /* and whether it starts as a method of a class with fields does */
    bool is_method;
    sub_t *here;
    atom env; /* %ENV, or 0 */
    UV now;   /* how many writes there were */
    /* the call that runs it, if only one does */
    op_t *caller;
    frame *frame;
    pin *pins;
    /* by its number: all that anything ever has */
    const struct leaf **ever;
    U32 cap_ever;
    /* the same for what code leaves that perl calls at any time: see read_late
     */
    const struct leaf **late;
    U32 cap_late, nlate;
    bool quiet; /* see has_value_now */
    /* what is written now, without what may stay there */
    const value_t *raw;
    /* the state is that of any time: a thing may seem to have no class yet
     * that had one before anything led to it */
    bool is_loose;
    /* the objects of the DESTROY that is read now */
    set_t dying;
    /* such code is read now. It left more than before */
    bool is_late, late_grew;
    bool may_end;               /* and may die, at any time */
    struct call_by_perl *calls; /* each DESTROY that perl may call */
    value_t thrown;             /* the references that die and warn get */
    atom sig;                   /* %SIG, or 0 */
    int sig_var;
    HV *perls; /* see is_perls */
    /* how many members the sets had that were joined */
    UV work;
    bool ever_grew, shared_grew;
    /* when something last grew that any code may meet: see news */
    UV news_at;
    /* the next call is one of many whose arguments are not known: they are
     * read as one */
    bool share;
    /* it is one of many that the call may be of */
    bool is_crowd;
    U8 *enters;  /* that of the shared sub that is read */
    run *writer; /* and that itself */
    run *open;   /* the innermost reading, of those in one state */
    /* the summary that is made of the sub that is read, or NULL */
    teller *telling;
    teller *tellers;
    U32 nmade, nheld;
    /* see fitting. All 0 between two of them */
    atom *fit_to, *fit_from;
    U32 cap_fit;
    /* how many calls got what a sub gave to others too, and how many things
     * got older */
    U32 joined, aged;
    UV matched_at; /* when a pattern last matched */
    UV joined_at;  /* when a sub last called itself */
    /* the target of an assignment: a `my` there is never seen without its
     * value */
    const op_t *written;
    /* the context of the sub or eval that is read */
    int want;
    bool grew; /* the last meet added something */
    /* a meet at the top of a loop: an array has no more positions than before
     */
    bool widen;
    bool defers; /* the program has a defer block */
    /* it may print to another handle, or close one */
    bool turns;
    /* the handles that it opens by their names */
    HV *opens;
    /* a warning about a way out of an eval may die */
    bool fatal;
    /* how many evals are open, or calls that must know how they die */
    int catching;
    /* how many leave_to are at work, one in another */
    int leaving;
    int depth;                   /* how many calls are open */
    int args;                    /* the variable @_ */
    int topic, argv;             /* the variables $_ and @ARGV */
    U32 *seen, seen_size, epoch; /* for a walk over the atoms */
    /* what goes into a call has the turn there, or 1 more: see hand_over */
    U32 *handed, handed_size, hand_turn;
    U32 *seen_sets, seen_sets_size;
    atom some_class; /* what code that nobody can read may bless into */
    HV *asks_for;    /* the globs of `defined &f` */
    /* counts what happens to the shared runs */
    UV event;
    /* packages without a sub here, and the first call of one of each */
    HV *not_here;
    /* a place on the stack of C, and how far from it op() may go */
    const char *stack_at;
    size_t stack_room;
} rhei;

/* If all the causes are wanted, the one that was found joins the others, and
 * the reading can go on. */
static bool
keep_cause(pTHX_ rhei *r)
{
    SSize_t i;
    if (!r->gave_up || !r->causes || r->over)
        return FALSE;
    for (i = 0; i <= av_top_index(r->causes)
                && !sv_eq(r->gave_up, *av_fetch(r->causes, i, 0));
         i++)
        NOOP;
    if (i > av_top_index(r->causes))
        av_push(r->causes, r->gave_up);
    else
        SvREFCNT_dec(r->gave_up);
    r->gave_up = NULL;
    return TRUE;
}

static void
give_up(pTHX_ rhei *r, const char *why, ...)
{
    va_list args;
    if (r->gave_up)
        return;
    va_start(args, why);
    r->gave_up = newSVpvs("");
    sv_vcatpvf(r->gave_up, why, &args);
    va_end(args);
    Perl_sv_catpvf(aTHX_ r->gave_up, " at %s line %" LINE_Tf,
                   r->file ? r->file : PL_origfilename, r->line);
    if (!r->following && !r->in_module)
        (void)keep_cause(aTHX_ r);
}

/* A limit. */
static void
too_much(pTHX_ rhei *r, const char *why)
{
    r->over = TRUE;
    give_up(aTHX_ r, "%s", why);
}

/* A text of the program may have a NUL in it, which strEQ would stop at. */
static bool
text_is(pTHX_ SV *text, const char *what)
{
    STRLEN len;
    const char *at = SvPV_nomg(text, len);
    return len == strlen(what) && memEQ(at, what, len);
}

/* Where that is in it for the last time, or NULL. */
static const char *
last_in(pTHX_ SV *text, const char *what)
{
    STRLEN len;
    const char *at = SvPV_nomg(text, len);
    return rninstr(at, at + len, what, what + strlen(what));
}

/* A text that is needed up to the end. */
static SV *
keep_text(pTHX_ rhei *r, SV *text)
{
    av_push(r->keep, text);
    return text;
}

static const char *
copy_text(pTHX_ rhei *r, const char *text, STRLEN len)
{
    char *to = TAKE(&r->memory, len + 1, char);
    Copy(text, to, len, char);
    return to;
}

/* ---- atoms and sets by what they are */

static U32
mix(UV a, UV b)
{
    UV h = (a ^ (a >> 29)) * (UV)0x9E3779B1 + b;
    h ^= h >> 15;
    h *= (UV)0x85EBCA6B;
    return (U32)(h ^ (h >> 13));
}

/* The index has a number in each place that is in use, and twice as many
 * places as it needs. */
static void
index_again(U32 **index, U32 *size, U32 n, U32 (*hash)(const rhei *, U32),
            const rhei *r)
{
    U32 i, at;
    if (n * 2 < *size)
        return;
    *size = *size ? *size * 2 : 1024;
    Safefree(*index);
    Newxz(*index, *size, U32);
    for (i = 1; i < n; i++) {
        for (at = hash(r, i) & (*size - 1); (*index)[at];
             at = (at + 1) & (*size - 1))
            NOOP;
        (*index)[at] = i;
    }
}

static U32
hash_of_atom(const rhei *r, U32 i)
{
    const atom_t *a = &r->atoms[i];
    return mix(a->a, ((UV)a->how << 8 | a->kind) * 31 + a->b);
}

static atom
atom_by(pTHX_ rhei *r, int how, int kind, UV a, U32 b)
{
    atom_t new;
    U32 at;
    Zero(&new, 1, atom_t);
    new.how = (U8)how;
    new.kind = (U8)kind;
    new.a = a;
    new.b = b;
    if (r->natoms == r->cap_atoms) {
        r->cap_atoms = r->cap_atoms ? r->cap_atoms * 2 : 512;
        Renew(r->atoms, r->cap_atoms, atom_t);
        if (!r->natoms) {
            Zero(r->atoms, 4, atom_t);
            r->atoms[WORLD].many = r->atoms[WORLD].taken = TRUE;
            r->atoms[KEPT].kind = r->atoms[MATCHED].kind = NAME;
            r->natoms = 4;
        }
    }
    new.many = how == BY_OLD || how == BY_WRITE || how == BY_PIECE
               || how == BY_LAST || how == BY_MATCH
               || (how == BY_PART && (b == THE_REST || r->atoms[a].many));
    r->atoms[r->natoms] = new;
    index_again(&r->atom_index, &r->size_atom_index, r->natoms, hash_of_atom,
                r);
    for (at = hash_of_atom(r, r->natoms) & (r->size_atom_index - 1);
         r->atom_index[at]; at = (at + 1) & (r->size_atom_index - 1)) {
        const atom_t *old = &r->atoms[r->atom_index[at]];
        if (old->how == how && old->kind == kind && old->a == a && old->b == b)
            return r->atom_index[at];
    }
    r->nobjects += kind == FIELDS;
    return r->atom_index[at] = r->natoms++;
}

static atom
atom_of_text(pTHX_ rhei *r, SV *text)
{
    STRLEN len;
    const char *pv = SvPV_nomg(text, len);
    SV **known =
        hv_fetch(r->texts, pv, SvUTF8(text) ? -(I32)len : (I32)len, 1);
    if (!SvIOK(*known)) {
        const atom a = atom_by(aTHX_ r, BY_TEXT, TEXT, PTR2UV(*known), 0);
        r->atoms[a].text = newSVpvn_flags(pv, len, SvUTF8(text));
        av_push(r->keep, r->atoms[a].text);
        sv_setuv(*known, a);
    }
    return (atom)SvUV(*known);
}

static U32
hash_of_set(const rhei *r, U32 i)
{
    const members *m = &r->sets[i];
    U32 h = m->n, k;
    for (k = 0; k < m->n; k++)
        h = mix(h, m->at[k]);
    return h;
}

/* An atom that is there as long as another one is, and leads to it. */
#define IS_FOR(t) \
    ((t)->how == BY_WRITE || (t)->how == BY_PIECE || (t)->how == BY_LAST)
#define BIT_OF(a) ((UV)1 << (mix(a, 0) & (8 * UVSIZE - 1)))

/* Each set and each tree has a bit for all that it leads to, and more than one
 * thing may have the same: without the bit of a thing, it does not lead there.
 */
static UV
mask_of_atom(const rhei *r, atom a)
{
    const atom_t *t = &r->atoms[a];
    UV mask;
    if (a == ABSENT || t->kind == TEXT)
        return 0;
    for (mask = BIT_OF(a); IS_FOR(t); t = &r->atoms[a]) {
        a = (atom)t->a;
        mask |= BIT_OF(a);
    }
    if (t->how == BY_PART && t->kind == NAME) /* what a closure sees */
        mask |= BIT_OF((atom)t->a);
    return mask;
}

/* It stands for any number of things from here on. */
/* Something grew that no state holds, and any code may meet it: what was read
 * before is to be read again. */
static bool
news(rhei *r)
{
    r->news_at = ++r->event;
    return TRUE;
}

static bool
now_many(rhei *r, atom a)
{
    if (!r->atoms[a].many)
        r->many_turn++;
    return r->atoms[a].many = TRUE;
}

/* The set of n atoms, which are in order. */
static set_t
set_of(pTHX_ rhei *r, const atom *at, U32 n)
{
    U32 i;
    if (!n)
        return 0;
    if (r->nsets + 1 >= r->cap_sets) {
        r->cap_sets = r->cap_sets ? r->cap_sets * 2 : 512;
        Renew(r->sets, r->cap_sets, members);
        if (!r->nsets) {
            r->sets[0].n = r->sets[0].texts = 0;
            r->sets[0].mask = 0;
            r->nsets = 1;
        }
    }
    r->sets[r->nsets].n = n;
    r->sets[r->nsets].at = at;
    index_again(&r->set_index, &r->size_set_index, r->nsets, hash_of_set, r);
    for (i = hash_of_set(r, r->nsets) & (r->size_set_index - 1);
         r->set_index[i]; i = (i + 1) & (r->size_set_index - 1)) {
        const members *old = &r->sets[r->set_index[i]];
        if (old->n == n && memEQ(old->at, at, n * sizeof(atom)))
            return r->set_index[i];
    }
    {
        atom *own = TAKE(&r->memory, n, atom);
        Copy(at, own, n, atom);
        r->sets[r->nsets].at = own;
    }
    r->sets[r->nsets].texts = 0;
    r->sets[r->nsets].shown = r->sets[r->nsets].fors = FALSE;
    r->sets[r->nsets].blurred_in = r->sets[r->nsets].aged_in = 0;
    r->sets[r->nsets].mask = 0;
    for (n = r->sets[r->nsets].n; n--;) {
        r->sets[r->nsets].texts += r->atoms[at[n]].kind == TEXT;
        r->sets[r->nsets].mask |= mask_of_atom(r, at[n]);
        r->sets[r->nsets].fors |= cBOOL(IS_FOR(&r->atoms[at[n]]));
    }
    return r->set_index[i] = r->nsets++;
}

static set_t
just(pTHX_ rhei *r, atom a)
{
    return set_of(aTHX_ r, &a, 1);
}

/* The union of many sets, without a number for each on the way. */
typedef struct {
    atom few[64], *at;
    U32 n, cap;
} pile;
static void
pile_start(pile *p)
{
    p->at = p->few;
    p->n = 0;
    p->cap = 64;
}

static void
pile_on(pTHX_ pile *p, const atom *at, U32 n)
{
    if (p->n + n > p->cap) {
        const U32 cap = (p->n + n) * 2;
        if (p->at == p->few) {
            Newx(p->at, cap, atom);
            Copy(p->few, p->at, p->n, atom);
        }
        else
            Renew(p->at, cap, atom);
        p->cap = cap;
    }
    Copy(at, p->at + p->n, n, atom);
    p->n += n;
}

/* Puts them in order, each once. What comes here is mostly two or three parts
 * that are in order already, so those are merged. */
static U32
in_order(pTHX_ rhei *r, atom *at, U32 n)
{
    atom *to = NULL;
    U32 i, j, end, last, k;
    for (;;) {
        for (i = 1; i < n && at[i - 1] < at[i]; i++)
            NOOP;
        r->work += n;
        if (i >= n)
            break;
        if (!to)
            Newx(to, n, atom);
        for (i = k = 0; i < n; i = last) {
            const U32 from = k;
            for (end = i + 1; end < n && at[end - 1] <= at[end]; end++)
                NOOP;
            for (last = end + (end < n); last < n && at[last - 1] <= at[last];
                 last++)
                NOOP;
            for (j = end; i < end || j < last;) {
                const atom a = j == last || (i < end && at[i] <= at[j])
                                   ? at[i++]
                                   : at[j++];
                if (k == from || to[k - 1] != a)
                    to[k++] = a;
            }
        }
        n = k;
        Copy(to, at, n, atom);
    }
    Safefree(to);
    return n;
}

static set_t
pile_done(pTHX_ rhei *r, pile *p)
{
    const set_t s = set_of(aTHX_ r, p->at, in_order(aTHX_ r, p->at, p->n));
    if (p->at != p->few)
        Safefree(p->at);
    return s;
}

static bool
has_atom(const rhei *r, set_t s, atom a)
{
    const atom *const at = r->sets[s].at;
    U32 from = 0, to = r->sets[s].n;
    while (from < to) {
        const U32 i = from + (to - from) / 2;
        if (at[i] == a)
            return TRUE;
        if (at[i] < a)
            from = i + 1;
        else
            to = i;
    }
    return FALSE;
}

/* Has the large one all that the small one has? (Else it is not worth it) */
static bool
has_all(rhei *r, set_t large, set_t small)
{
    const members m = r->sets[small];
    U32 i;
    if (m.n > r->sets[large].n >> 4)
        return FALSE;
    r->work += m.n;
    for (i = 0; i < m.n; i++)
        if (!has_atom(r, large, m.at[i]))
            return FALSE;
    return TRUE;
}

static set_t
both(pTHX_ rhei *r, set_t a, set_t b)
{
    atom few[64], *all = few;
    U32 i = 0, j = 0, n = 0;
    set_t c;
    const U32 slot = mix(a, b) & 4095;
    if (a == b || !b)
        return a;
    if (!a)
        return b;
    if (r->unions[slot].a == a && r->unions[slot].b == b)
        return r->unions[slot].both;
    if (has_all(r, a, b))
        return a;
    if (has_all(r, b, a))
        return b;
    {
        const members ma = r->sets[a], mb = r->sets[b];
        if (ma.n + mb.n > 64)
            Newx(all, ma.n + mb.n, atom);
        while (i < ma.n || j < mb.n) {
            if (j == mb.n || (i < ma.n && ma.at[i] < mb.at[j]))
                all[n++] = ma.at[i++];
            else if (i == ma.n || mb.at[j] < ma.at[i])
                all[n++] = mb.at[j++];
            else {
                all[n++] = ma.at[i++];
                j++;
            }
        }
    }
    r->work += n;
    c = set_of(aTHX_ r, all, n);
    if (all != few)
        Safefree(all);
    r->unions[slot].a = a;
    r->unions[slot].b = b;
    r->unions[slot].both = c;
    return c;
}

/* The members that are texts, or those that are not. */
static set_t
texts_only(pTHX_ rhei *r, set_t s, bool texts)
{
    atom few[64], *some = few;
    U32 i, n = 0;
    const members m = r->sets[s];
    if (m.texts == (texts ? m.n : 0))
        return s;
    if (m.texts == (texts ? 0 : m.n))
        return 0;
    if (m.n > 64)
        Newx(some, m.n, atom);
    for (i = 0; i < m.n; i++)
        if ((r->atoms[m.at[i]].kind == TEXT) == texts)
            some[n++] = m.at[i];
    s = set_of(aTHX_ r, some, n);
    if (some != few)
        Safefree(some);
    return s;
}

static set_t
without(pTHX_ rhei *r, set_t s, atom a)
{
    atom few[64], *some = few;
    U32 i, n = 0;
    const members m = r->sets[s];
    if (!s || !has_atom(r, s, a))
        return s;
    if (m.n > 64)
        Newx(some, m.n, atom);
    for (i = 0; i < m.n; i++)
        if (m.at[i] != a)
            some[n++] = m.at[i];
    s = set_of(aTHX_ r, some, n);
    if (some != few)
        Safefree(some);
    return s;
}

/* (set: no call, as one that makes a set may move them all) */
#define EACH(r, set, i, a) \
    for (i = 0; i < (r)->sets[set].n && (a = (r)->sets[set].at[i], TRUE); i++)

/* ---- values */

#define MOST_TEXTS 16
#define MOST_LIST 16

static value_t
of_type(type_t t)
{
    value_t v;
    v.type = t;
    v.set = 0;
    return v;
}

/* Only the members in `mask` are left. */
static value_t
limit(pTHX_ rhei *r, value_t v, type_t mask)
{
    v.type &= mask | LISTED | CLEAN;
    if (!(v.type & STR))
        v.type &= ~CLEAN;
    if (!(v.type & TEXTS))
        v.type &= ~LISTED;
    if (v.set && !(v.type & LISTED))
        v.set = texts_only(aTHX_ r, v.set, FALSE);
    if (v.set && !(v.type & REF_))
        v.set = texts_only(aTHX_ r, v.set, TRUE);
    return v;
}

static value_t
join(pTHX_ rhei *r, value_t a, value_t b)
{
    value_t v;
    const bool a_listed = a.type & LISTED || !(a.type & TEXTS),
               b_listed = b.type & LISTED || !(b.type & TEXTS);
    if (a.type == b.type && a.set == b.set)
        return a;
    v.type = (a.type | b.type) & ~(LISTED | CLEAN);
    if (v.type & STR && (a.type & CLEAN || !(a.type & STR))
        && (b.type & CLEAN || !(b.type & STR)))
        v.type |= CLEAN;
    v.set = both(aTHX_ r, a.set, b.set);
    if (v.type & TEXTS && a_listed && b_listed)
        v.type |= LISTED;
    if (v.set && !(v.type & LISTED))
        v.set = texts_only(aTHX_ r, v.set, FALSE);
    else if (r->sets[v.set].n > MOST_TEXTS) {
        /* (which may move the sets) */
        const set_t texts = texts_only(aTHX_ r, v.set, TRUE);
        if (r->sets[texts].n > MOST_TEXTS) {
            v.type &= ~LISTED;
            v.set = texts_only(aTHX_ r, v.set, FALSE);
        }
    }
    return v;
}

static value_t
with_type(pTHX_ rhei *r, value_t v, type_t t)
{
    return join(aTHX_ r, v, of_type(t));
}

static value_t
ref_to(pTHX_ rhei *r, atom a)
{
    value_t v;
    v.type = REF_;
    v.set = just(aTHX_ r, a);
    return v;
}

static value_t
of_text(pTHX_ rhei *r, SV *text)
{
    value_t v;
    v.type = type_of(aTHX_ text);
    v.set = 0;
    /* 2.9999999999999996 has the text of 3 */
    if (v.type == NUM && SvNOK(text)) {
        const char *pv = SvPV_nolen(text);
        if (!strpbrk(pv, ".e"))
            return v;
    }
    if (v.type & TEXTS && !(v.type & (GLOB | BOOL_ | DUAL))) {
        v.type |= LISTED;
        v.set = just(aTHX_ r, atom_of_text(aTHX_ r, text));
    }
    return v;
}

/* The texts that the value may be as a string, or FALSE if they are not known.
 */
static bool
known_texts(pTHX_ rhei *r, value_t v, set_t *texts)
{
    *texts = 0;
    if (v.type & (REFS | GLOB | DUAL))
        return FALSE;
    if (v.type & (TEXTS & ~BOOL_) && !(v.type & LISTED))
        return FALSE;
    *texts = texts_only(aTHX_ r, v.set, TRUE);
    if (v.type & (UNDEFS | FALSE_))
        *texts = both(
            aTHX_ r, *texts,
            just(aTHX_ r, atom_of_text(aTHX_ r, sv_2mortal(newSVpvs("")))));
    if (v.type & TRUE_)
        *texts = both(
            aTHX_ r, *texts,
            just(aTHX_ r, atom_of_text(aTHX_ r, sv_2mortal(newSVpvs("1")))));
    return TRUE;
}

/* ---- the copy of the ops */

static int
kind_of_name(char sigil)
{
    return sigil == '@'   ? ARRAY
           : sigil == '%' ? HASH
           : sigil == '&' ? CODE
                          : CELL;
}

/* What tells a variable from others is an address and its sigil. */
static SV **
var_at(pTHX_ const rhei *r, const void *at, char sigil, bool is_new)
{
    struct {
        const void *at;
        char sigil[sizeof(void *)];
    } id;
    Zero(&id, 1, id);
    id.at = at;
    id.sigil[0] = sigil;
    return hv_fetch(r->var_index, (const char *)&id, sizeof(id), is_new);
}

static int
new_var(pTHX_ rhei *r, PADNAME *pad, GV *gv, const char *name, STRLEN len)
{
    SV **const known = var_at(
        aTHX_ r, pad ? (const void *)pad : (const void *)gv, name[0], TRUE);
    var_t *v;
    if (SvIOK(*known))
        return (int)SvIVX(*known);
    if (r->nvars == r->cap) {
        r->cap = r->cap ? r->cap * 2 : 64;
        Renew(r->vars, r->cap, var_t);
    }
    v = &r->vars[r->nvars];
    Zero(v, 1, var_t);
    v->name = copy_text(aTHX_ r, name, len);
    v->line = r->line;
    v->key = atom_by(aTHX_ r, BY_VAR, NAME, r->nvars, 0);
    v->own = atom_by(aTHX_ r, BY_VAR, kind_of_name(name[0]), r->nvars, 0);
    if (pad) {
        v->pad = pad;
        PadnameREFCNT_inc(pad);
    }
    if (gv) {
        v->gv = gv;
        av_push(r->keep, SvREFCNT_inc_simple_NN((SV *)gv));
    }
    sv_setiv(*known, r->nvars);
    return r->nvars++;
}

/* The variable in a slot of a pad: the same number in each sub that can see
 * it, or -1 for a slot that has no name. */
static int
pad_var(pTHX_ rhei *r, CV *cv, PADOFFSET targ)
{
    PADNAMELIST *names = PadlistNAMES(CvPADLIST(cv));
    PADNAME *name;
    if (!targ || (SSize_t)targ > PadnamelistMAX(names))
        return -1;
    name = PadnamelistARRAY(names)[targ];
    if (!name || !PadnamePV(name) || !PadnameLEN(name))
        return -1;
    /* it is declared further out, and this slot says where */
    while (PadnameOUTER(name) && !(CvIsMETHOD(cv) && PadnameIsFIELD(name))) {
        PADNAME *const inner = name;
        const PADOFFSET at = targ = PARENT_PAD_INDEX(name);
        cv = CvOUTSIDE(cv);
        if (!cv || !CvPADLIST(cv)) {
            give_up(aTHX_ r, "a variable of a sub that is gone");
            return -1;
        }
        name = PadnamelistARRAY(PadlistNAMES(CvPADLIST(cv)))[at];
        /* a closure in the start of a field: what sets the fields is no method
         * yet when perl compiles that */
        if (name && PadnameIsFIELD(name) && !PadnameOUTER(name)) {
            name = inner;
            break;
        }
        if (!name || !PadnamePV(name) || !PadnameLEN(name))
            return -1;
    }
    {
        const int var =
            new_var(aTHX_ r, name, NULL, PadnamePV(name), PadnameLEN(name));
        if (PadnamePV(name)[0] == '&' && !r->vars[var].outer) {
            r->vars[var].outer = cv;
            r->vars[var].slot = targ;
            av_push(r->keep, SvREFCNT_inc_simple_NN((SV *)cv));
        }
        r->vars[var].is_state = cBOOL(PadnameIsSTATE(name));
        return var;
    }
}

static int
glob_var(pTHX_ rhei *r, GV *gv, char sigil)
{
    const char *name = GvNAME(gv);
    SV *full;
    if (GvSTASH(gv) != PL_defstash)
        full =
            Perl_newSVpvf(aTHX_ "%c%s::%s", sigil, HvNAME(GvSTASH(gv)), name);
    else if (name[0] && (U8)name[0] < ' ')
        full =
            Perl_newSVpvf(aTHX_ "%c^%c%s", sigil, toCTRL(name[0]), name + 1);
    else
        full = Perl_newSVpvf(aTHX_ "%c%s", sigil, name);
    sv_2mortal(full);
    return new_var(aTHX_ r, NULL, gv, SvPVX(full), SvCUR(full));
}

/* A glob is a set of names: a variable for each kind of thing. Its sub is one
 * of them, but only once the glob is opened, as something may assign to it. */
static const char SLOTS[] = "$@%&";

/* Its variable of that kind, or -1 if it is not open. */
static int
slot_of(pTHX_ const rhei *r, const GV *gv, char sigil)
{
    SV **known = gv ? var_at(aTHX_ r, gv, '&', FALSE) : NULL;
    if (!known || !SvIOK(*known) || !r->vars[SvIVX(*known)].reached)
        return -1;
    known = var_at(aTHX_ r, gv, sigil, FALSE);
    return known && SvIOK(*known) ? (int)SvIVX(*known) : -1;
}

/* The glob itself. A scalar that has a glob as its value is a copy with the
 * same things. */
static GV *
true_glob(const SV *sv)
{
    const GV *gv = (const GV *)sv;
    if (!isGV_with_GP(sv))
        return NULL;
    if (SvFAKE(sv))
        return GvEGV(gv) && isGV_with_GP(GvEGV(gv))
                       && GvGP(GvEGV(gv)) == GvGP(gv)
                   ? GvEGV(gv)
                   : NULL;
    return GvSTASH(gv) ? (GV *)gv : NULL;
}

#define IS_STATEMENT(o)                                   \
    ((o)->type == OP_NEXTSTATE || (o)->type == OP_DBSTATE \
     || ((o)->type == OP_NULL                             \
         && ((o)->was == OP_NEXTSTATE || (o)->was == OP_DBSTATE)))

/* shortcut: a defer block is read again for each place that leaves it, which
 * is slow for one in another in another. Join the states that leave with the
 * same blocks to run when a real program comes to this. */
#define MOST_SCRATCH ((size_t)512 << 20)
#ifndef MOST_DEAD /* (perl Makefile.PL DEFINE=-DMOST_DEAD=0 tests sweep()) */
#define MOST_DEAD ((size_t)64 << 20) /* before the next sweep() */
#endif
#define MOST_WORK ((UV)1 << 30) /* some seconds */
#define PART_OF_LIMITS \
    32 /* for what is read apart: there may be a thousand subs */
#define DEEPEST                                                          \
    1000 /* the copy and the rules call themselves for each level of the \
            program */

/* Behind the digits that a pattern has here, maybe with a sign, or NULL. \d
 * means more than 0 to 9 without /a. */
static const char *
skip_digits(const char *c, const char *end, bool is_ascii)
{
    if (end - c > 2 && *c == '-' && c[1] == '?')
        c += 2;
    else if (end - c > 5 && (strnEQ(c, "[-+]?", 5) || strnEQ(c, "[+-]?", 5)))
        c += 5;
    if (end - c > 2 && is_ascii && strnEQ(c, "\\d", 2))
        c += 2;
    else if (end - c > 5 && strnEQ(c, "[0-9]", 5))
        c += 5;
    else
        return NULL;
    if (c < end && *c == '+')
        c++;
    else if (end - c > 2 && *c == '{' && isDIGIT_A(c[1]) && c[1] != '0') {
        const char *to = c + 1;
        while (to < end && isDIGIT_A(*to))
            to++;
        while (to < end && isBLANK_A(*to))
            to++;
        if (to < end && *to == ',') {
            for (to++; to < end && isBLANK_A(*to); to++)
                NOOP;
            while (to < end && isDIGIT_A(*to))
                to++;
            while (to < end && isBLANK_A(*to))
                to++;
        }
        /* (else the { is a text) */
        if (to < end && *to == '}')
            c = to + 1;
    }
    return c;
}

/* Is there nothing else in this group? */
static bool
is_digits(const char *c, const char *end, bool is_ascii)
{
    c = skip_digits(c, end, is_ascii);
    return c && c < end && *c == ')';
}

/* Does it match only what is a number as a whole? */
static bool
is_number_pattern(const char *c, const char *end, bool is_ascii)
{
    bool in_group = FALSE, may_miss = FALSE;
    if (end - c > 1 && *c == '^')
        c++;
    else if (end - c > 2 && strnEQ(c, "\\A", 2))
        c += 2;
    else
        return FALSE;
    if (c < end && *c == '(' && c + 1 < end && c[1] != '?') {
        in_group = TRUE;
        c++;
    }
    if (!(c = skip_digits(c, end, is_ascii)))
        return FALSE;
    if (end - c > 5 && strnEQ(c, "(?:\\.", 5)) {
        may_miss = TRUE;
        c += 3;
    }
    if (end - c > 2 && strnEQ(c, "\\.", 2)) {
        c += 2;
        if (*c == '-' || strnEQ(c, "[-", 2) || strnEQ(c, "[+", 2)
            || !(c = skip_digits(c, end, is_ascii)))
            return FALSE;
    }
    if (may_miss) {
        if (end - c < 2 || !strnEQ(c, ")?", 2))
            return FALSE;
        c += 2;
    }
    if (in_group) {
        if (c == end || *c != ')')
            return FALSE;
        c++;
    }
    return (end - c == 1 && *c == '$')
           || (end - c == 2 && *c == '\\' && (c[1] == 'z' || c[1] == 'Z'));
}

/* Which groups take part in each match? A group in one of several ways or that
 * may be there no times does not. What this does not know well leaves all of
 * them out. */
static UV
sure_groups(const char *at, const char *end, bool spaced, U32 n, bool is_ascii,
            UV *digits)
{
    struct {
        U32 outer, inner;
        bool ways, may_miss;
    } open[64];
    int depth = 0;
    U32 count = 0;
    UV sure = ~(UV)0;
    const char *c;
    bool flagged = FALSE, has_comment = FALSE;
#define NOT_SURE(from)        \
    (sure &=                  \
     ~(((UV)1 << (count + 1)) \
       - ((UV)1 << ((from)    \
                    + 1)))) /* those after it, up to the last so far */
    Zero(open, 1, open[0]);
    if (n > 62)
        return 0;
    for (c = at; c < end; c++) {
        if (*c == '\\') {
            c += c + 1 < end && c[1] == 'c' ? 2 : 1;
            continue;
        }
        if (*c == '#')
            has_comment = TRUE;
        if (*c == '#' && spaced) {
            while (c < end && *c != '\n')
                c++;
            continue;
        }
        if (*c == '[') {
            c++;
            if (c < end && *c == '^')
                c++;
            if (c < end && *c == ']')
                c++;
            for (; c < end && *c != ']'; c++) {
                if (*c == '\\')
                    c += c + 1 < end && c[1] == 'c' ? 2 : 1;
                else if (*c == '[' && c + 1 < end && c[1] == ':') {
                    const char *k = c + 2;
                    while (k + 1 < end && (isALPHA_A(*k) || *k == '^'))
                        k++;
                    if (k + 1 < end && k[0] == ':' && k[1] == ']')
                        c = k + 1;
                }
            }
            continue;
        }
        if (*c == '|') {
            open[depth].ways = TRUE;
            continue;
        }
        if (*c == '(') {
            bool captures = FALSE, may_miss = FALSE;
            if (c + 1 < end && c[1] == '*')
                return 0;
            if (c + 1 < end && c[1] == '?') {
                const char k = c + 2 < end ? c[2] : 0,
                           k2 = c + 3 < end ? c[3] : 0;
                if (k == '#') {
                    while (c < end && *c != ')')
                        c++;
                    continue;
                }
                else if (k == ':' || k == '=' || k == '>')
                    NOOP;
                else if (k == '!')
                    may_miss = TRUE;
                else if (k == '<' && (k2 == '=' || k2 == '!'))
                    may_miss = k2 == '!';
                else if (k == '<' || k == '\'' || (k == 'P' && k2 == '<'))
                    captures = TRUE;
                else if (k == '^' || k == '-' || isLOWER_A(k)) {
                    const char *f = c + 2;
                    while (f < end
                           && (*f == '^' || *f == '-' || isLOWER_A(*f))) {
                        if (*f == 'x' || *f == '^')
                            flagged = TRUE;
                        if (*f == 'n')
                            return 0;
                        f++;
                    }
                    if (f == end || (*f != ':' && *f != ')'))
                        return 0;
                    c = f;
                    if (*f == ')')
                        continue;
                }
                else
                    return 0;
            }
            else
                captures = TRUE;
            if (++depth == C_ARRAY_LENGTH(open))
                return 0;
            open[depth].outer = count;
            if (captures)
                count++;
            const char *in = c + 1;
            /* it has a name */
            if (captures && end - c > 3 && in[0] == '?' && in[1] == '<'
                && isIDFIRST_A(in[2]))
                while (in < end && *in++ != '>')
                    NOOP;
            if (captures && *in != '?' && is_digits(in, end, is_ascii))
                *digits |= (UV)1 << count;
            open[depth].inner = count;
            open[depth].ways = FALSE;
            open[depth].may_miss = may_miss;
            continue;
        }
        if (*c == ')') {
            const char *q = c + 1;
            if (!depth)
                return 0;
            while (q < end && (spaced || flagged)
                   && (isSPACE_A(*q) || (spaced && *q == '#'))) {
                if (*q == '#')
                    while (q < end && *q != '\n')
                        q++;
                else
                    q++;
            }
            if (q < end && (spaced || flagged) && (*q == '#' || !isASCII(*q)))
                return 0;
            if (q + 2 < end && q[0] == '(' && q[1] == '?' && q[2] == '#')
                return 0;
            if (q < end && *q == '{') { /* {0,3} and {,3} */
                const char *k = q + 1;
                while (k < end && isSPACE_A(*k))
                    k++;
                if (k < end && (*k == ',' || *k == '0'))
                    open[depth].may_miss = TRUE;
            }
            if (q < end && (*q == '?' || *q == '*'))
                open[depth].may_miss = TRUE;
            if (open[depth].may_miss)
                NOT_SURE(open[depth].outer);
            else if (open[depth].ways)
                NOT_SURE(open[depth].inner);
            depth--;
        }
    }
    return depth || open[0].ways || count != n || (flagged && has_comment)
               ? 0
               : sure;
#undef NOT_SURE
}

static op_t *copy_op(pTHX_ rhei *r, CV *cv, OP *o, int depth);

/* The parts of an op with a pattern that are no kids of it. The string is
 * always its first kid then, but that of a split. */
static void
copy_pattern(pTHX_ rhei *r, CV *cv, OP *o, op_t *to, int depth)
{
    const bool is_trans = o->op_type == OP_TRANS || o->op_type == OP_TRANSR,
               is_split = o->op_type == OP_SPLIT;
    const PMOP *const pm = is_trans ? NULL : cPMOPo;
    op_t *k;
    if (!is_split && o->op_type != OP_QR && !(o->op_flags & OPf_STACKED)) {
        op_t *string = TAKE(&r->memory, 1, op_t);
        *string = *to;
        string->type = OP_PADSV;
        string->flags = OPf_WANT_SCALAR;
        string->private = 0;
        string->var = o->op_targ ? pad_var(aTHX_ r, cv, o->op_targ)
                                 : glob_var(aTHX_ r, PL_defgv, '$');
        string->sibling = to->first;
        string->first = NULL;
        to->first = string;
        if (string->var < 0)
            give_up(aTHX_ r, "no rule for %s", PL_op_name[o->op_type]);
    }
    to->var = -1;
    if (is_trans)
        return;
    for (k = to->first; k; k = k->sibling) /* use re 'eval' */
        if (k->type == OP_REGCOMP && k->flags & OPf_SPECIAL) {
            give_up(aTHX_ r, "code in a pattern");
            if (r->gave_up)
                return;
        }
    if (o->op_type == OP_MATCH || o->op_type == OP_SUBST)
        to->has_match = TRUE;
    if (pm->op_code_list || pm->op_pmflags & (PMf_HAS_CV | PMf_USE_RE_EVAL)) {
        give_up(aTHX_ r, "code in a pattern");
        if (r->gave_up)
            return;
    }
    {
        pattern *p = TAKE(&r->memory, 1, pattern);
        REGEXP *rx = PM_GETRE(pm);
        p->known = cBOOL(rx);
        for (k = to->first; k; k = k->sibling)
            if (k->type == OP_REGCOMP)
                p->known = FALSE;
        p->all = cBOOL(pm->op_pmflags & PMf_GLOBAL);
        p->keeps = cBOOL(pm->op_pmflags & PMf_NONDESTRUCT);
        if (p->known) {
            HV *names = RXp_PAREN_NAMES(ReANY(rx));
            HE *he;
            p->empty = !RX_PRELEN(rx);
            p->n = RX_NPARENS(rx);
            if (p->empty
                || get_regex_charset(RX_EXTFLAGS(rx)) == REGEX_LOCALE_CHARSET
                || pm->op_pmflags & PMf_ONCE)
                NOOP;
            else
                p->rx = (REGEXP *)keep_text(aTHX_ r,
                                            SvREFCNT_inc_simple_NN((SV *)rx));
            p->fills = RX_MINLEN(rx) > 0;
            p->sure =
                sure_groups(RX_PRECOMP(rx), RX_PRECOMP(rx) + RX_PRELEN(rx),
                            cBOOL(RX_EXTFLAGS(rx) & RXf_PMf_EXTENDED), p->n,
                            get_regex_charset(RX_EXTFLAGS(rx))
                                    == REGEX_ASCII_RESTRICTED_CHARSET
                                || get_regex_charset(RX_EXTFLAGS(rx))
                                       == REGEX_ASCII_MORE_RESTRICTED_CHARSET,
                            &p->digits);
            p->is_number =
                !(RX_EXTFLAGS(rx) & RXf_PMf_MULTILINE)
                && is_number_pattern(
                    RX_PRECOMP(rx), RX_PRECOMP(rx) + RX_PRELEN(rx),
                    get_regex_charset(RX_EXTFLAGS(rx))
                            == REGEX_ASCII_RESTRICTED_CHARSET
                        || get_regex_charset(RX_EXTFLAGS(rx))
                               == REGEX_ASCII_MORE_RESTRICTED_CHARSET);
            if (names && HvUSEDKEYS(names)) {
                p->names = TAKE(&r->memory, HvUSEDKEYS(names), group_name);
                hv_iterinit(names);
                while ((he = hv_iternext(names))) {
                    SV *at = HeVAL(he);
                    group_name *g = &p->names[p->nnames++];
                    I32 *own;
                    g->n = (U32)SvIVX(at);
                    own = TAKE(&r->memory, g->n + 1, I32);
                    Copy((const I32 *)SvPVX(at), own, g->n, I32);
                    g->at = own;
                    g->name = keep_text(aTHX_ r, newSVsv(hv_iterkeysv(he)));
                }
            }
        }
        to->pat = p;
    }
    if (o->op_type == OP_SUBST && pm->op_pmreplrootu.op_pmreplroot) {
        op_t **last = &to->first;
        while (*last)
            last = &(*last)->sibling;
        *last =
            copy_op(aTHX_ r, cv, pm->op_pmreplrootu.op_pmreplroot, depth + 1);
    }
    if (is_split && o->op_private & OPpSPLIT_ASSIGN
        && !(o->op_flags & OPf_STACKED)) {
        if (o->op_private & OPpSPLIT_LEX)
            to->var = pad_var(aTHX_ r, cv, pm->op_pmreplrootu.op_pmtargetoff);
#ifdef USE_ITHREADS
        else
            to->var = glob_var(
                aTHX_ r, (GV *)PAD_SVl(pm->op_pmreplrootu.op_pmtargetoff),
                '@');
#else
        else
            to->var = glob_var(aTHX_ r, pm->op_pmreplrootu.op_pmtargetgv, '@');
#endif
    }
}

static void
test_by_text(op_t *k)
{
    k->in_value = TRUE;
    if (k->type == OP_NULL || k->type == OP_OR || k->type == OP_AND)
        for (k = k->first; k; k = k->sibling)
            test_by_text(k);
}

static op_t *
copy_op(pTHX_ rhei *r, CV *cv, OP *o, int depth)
{
    const char *was_file = r->file;
    const line_t was_line = r->line;
    line_t cop_line = r->cop_line;
    bool sorts = FALSE; /* it uses $a and $b */
    op_t *to = TAKE(&r->memory, 1, op_t), **kid = &to->first;
    const OP *last = NULL;
    OP *from;
    to->type = o->op_type;
    to->flags = o->op_flags;
    to->private = o->op_private;
    to->targ = o->op_targ;
    to->var = -1;
    to->stash = r->stash;
    to->cop_line = r->cop_line;
    to->hush = r->hush;
    if (depth > DEEPEST) {
        too_much(aTHX_ r, "it is nested too deeply");
        return to;
    }

    switch (o->op_type) {
    case OP_NULL:
        to->was = (OPCODE)o->op_targ;
        /* as that of an elsif */
        if (to->was == OP_NEXTSTATE || to->was == OP_DBSTATE)
            r->line = CopLINE(cCOPo);
        break;
    case OP_NEXTSTATE:
    case OP_DBSTATE: {
        const char *label = CopLABEL(cCOPo), *file = CopFILE(cCOPo);
        r->line = r->cop_line = CopLINE(cCOPo);
        if (!r->first_line)
            r->first_line = r->line;
        if (file && (!r->file || strNE(file, r->file)))
            r->file = copy_text(aTHX_ r, file, strlen(file));
        if (!specialWARN(cCOPo->cop_warnings)
            && isWARNf_on(cCOPo->cop_warnings, WARN_EXITING))
            r->fatal = TRUE;
        if (!specialWARN(cCOPo->cop_warnings)
            && (isWARNf_on(cCOPo->cop_warnings, WARN_UNINITIALIZED)
                || isWARNf_on(cCOPo->cop_warnings, WARN_NUMERIC)
                || isWARNf_on(cCOPo->cop_warnings, WARN_MISC)))
            r->may_stop = TRUE;
        r->hush =
            cCOPo->cop_warnings == pWARN_NONE
                    || cCOPo->cop_warnings == pWARN_STD
                ? ~(type_t)0
            : specialWARN(cCOPo->cop_warnings)
                ? NONE
                : (isWARN_on(cCOPo->cop_warnings, WARN_UNINITIALIZED) ? NONE
                                                                      : UNDEFS)
                      | (isWARN_on(cCOPo->cop_warnings, WARN_NUMERIC) ? NONE
                                                                      : TEXTS);
        if (label)
            to->label = copy_text(aTHX_ r, label, strlen(label));
        r->stash = CopSTASH(cCOPo);
        if (r->compiling && r->stash == r->compiling->package)
            r->compiling->in_package = TRUE;
        break;
    }
    case OP_MULTIPARAM: {
        const struct op_multiparam_aux *aux =
            (const struct op_multiparam_aux *)cUNOP_AUXo->op_aux;
        signature_t *sig = TAKE(&r->memory, 1, signature_t);
        size_t i;
        sig->least = (U32)aux->min_args;
        sig->n = (U32)aux->n_positional;
        sig->nnamed = (U32)aux->n_named;
        sig->slurpy = aux->slurpy;
        sig->rest =
            aux->slurpy_padix ? pad_var(aTHX_ r, cv, aux->slurpy_padix) : -1;
        sig->vars = TAKE(&r->memory, sig->n + 1, int);
        for (i = 0; i < sig->n; i++)
            sig->vars[i] = aux->param_padix[i]
                               ? pad_var(aTHX_ r, cv, aux->param_padix[i])
                               : -1;
        sig->named = TAKE(&r->memory, sig->nnamed + 1, named_t);
        for (i = 0; i < sig->nnamed; i++) {
            const struct op_multiparam_named_aux *named = aux->named + i;
            sig->named[i].name = atom_of_text(
                aTHX_ r, sv_2mortal(newSVpvn_utf8(named->namepv,
                                                  named->namelen, TRUE)));
            sig->named[i].var = pad_var(aTHX_ r, cv, named->padix);
            sig->named[i].required = named->is_required;
        }
        to->sig = sig;
        break;
    }
    case OP_METHOD_NAMED:
    case OP_METHOD_SUPER:
    case OP_METHOD_REDIR:
    case OP_METHOD_REDIR_SUPER:
        to->method = keep_text(aTHX_ r, newSVsv(cMETHOPo_meth));
        to->is_super = o->op_type == OP_METHOD_SUPER
                       || o->op_type == OP_METHOD_REDIR_SUPER;
        if (o->op_type == OP_METHOD_REDIR
            || o->op_type == OP_METHOD_REDIR_SUPER)
            to->klass = keep_text(aTHX_ r, newSVsv(cMETHOPo_rclass));
        break;
    case OP_METHOD:
        break;
    case OP_METHSTART: {
        r->is_method = TRUE;
        /* nothing else is in it */
        to->is_list = OpHAS_SIBLING(o) && OpSIBLING(o)->op_type == OP_STUB;
        const UNOP_AUX_item *aux = cUNOP_AUXo->op_aux;
        const int n = aux ? (int)aux[0].uv : 0,
                  params = o->op_private & OPpINITFIELDS
                               ? pad_var(aTHX_ r, cv, 2)
                               : -1;
        int i;
        to->var = pad_var(aTHX_ r, cv, 1);
        to->count = (U32)(params + 1);
        to->nmore = 2 * n;
        to->more = TAKE(&r->memory, 2 * n + 1, int);
        for (i = 0; i < n; i++) {
            to->more[2 * i] = pad_var(aTHX_ r, cv, aux[2 + 2 * i].uv);
            to->more[2 * i + 1] = (int)aux[3 + 2 * i].uv;
        }
        break;
    }
    case OP_INITFIELD:
        to->var = pad_var(aTHX_ r, cv, o->op_targ);
        to->count = (U32)cUNOP_AUXo->op_aux[0].uv;
        to->nmore = 1;
        to->more = TAKE(&r->memory, 1, int);
        to->more[0] = pad_var(aTHX_ r, cv, 1);
        break;
    case OP_PARAMTEST:
    case OP_PARAMSTORE:
        if (o->op_targ)
            to->var = pad_var(aTHX_ r, cv, o->op_targ);
        break;
    case OP_LAST:
    case OP_NEXT:
    case OP_REDO:
        if (!(o->op_flags & (OPf_SPECIAL | OPf_STACKED | OPf_KIDS)))
            to->label =
                copy_text(aTHX_ r, cPVOPo->op_pv, strlen(cPVOPo->op_pv));
        break;
    case OP_CONST: {
        /* a copy, as to ask a number for its text changes it */
        SV *sv = cSVOPo_sv;
        /* the fields of a parent class */
        if (sv && SvTYPE(sv) == SVt_PVCV) {
            to->callee = keep_text(aTHX_ r, SvREFCNT_inc_simple_NN(sv));
            break;
        }
        if (sv && SvROK(sv) && !SvOBJECT(SvRV(sv)) && !SvROK(SvRV(sv))
            && SvTYPE(SvRV(sv)) < SVt_PVAV && !isGV(SvRV(sv))) {
            to->is_ref = TRUE;
            sv = SvRV(sv);
        }
        else if (sv
                 && SvTYPE(sv)
                        == SVt_PVAV) { /* perl made a list when it compiled */
            AV *list = (AV *)sv;
            type_t all = NONE;
            to->is_list = TRUE;
            to->count = (U32)av_count(list);
            to->each = TAKE(&r->memory, MOST_LIST, value_t);
            for (U32 i = 0; i < to->count; i++) {
                SV **at = av_fetch(list, i, 0);
                all |= at && !SvROK(*at) ? type_of(aTHX_ *at)
                       : at              ? KNOWN
                                         : UNSET;
                if (i < MOST_LIST && at && SvOK(*at) && !SvROK(*at))
                    to->each[i] = of_text(aTHX_ r, sv_mortalcopy(*at));
            }
            to->constant = of_type(all);
            break;
        }
        to->is_number = sv && SvNIOKp(sv);
        to->is_vstring = sv && SvVOK(sv);
        if (sv && SvROK(sv))
            to->data = keep_text(aTHX_ r, SvREFCNT_inc_simple_NN(sv));
        if (!sv || SvROK(sv) || to->is_ref)
            NOOP;
        else if (SvPOK(sv) && !SvCUR(sv))
            to->unit = '"';
        else if (SvNIOK(sv) && !SvPOK(sv))
            to->unit = SvNV_nomg(sv) == 0 ? '0' : SvNV_nomg(sv) == 1 ? '1' : 0;
        to->constant = sv && SvOK(sv) && !SvROK(sv)
                           ? of_text(aTHX_ r, sv_mortalcopy(sv))
                           : of_type(type_of(aTHX_ sv));
        break;
    }
    case OP_GV:
        to->callee = (SV *)cGVOPo_gv;
        if (to->callee) {
            if (SvROK(to->callee))
                to->callee = SvRV(to->callee);
            av_push(r->keep, SvREFCNT_inc_simple_NN(to->callee));
        }
        break;
    case OP_MULTICONCAT: {
        const UNOP_AUX_item *aux = cUNOP_AUXo->op_aux;
        const char *at = aux[PERL_MULTICONCAT_IX_PLAIN_PV].pv;
        const SSize_t n = aux[PERL_MULTICONCAT_IX_NARGS].ssize + 1;
        SSize_t i;
        if (at)
            to->between = TAKE(&r->memory, n, SV *);
        for (i = 0; at && i < n; i++) {
            const SSize_t len = aux[PERL_MULTICONCAT_IX_LENGTHS + i].ssize;
            if (len > 0)
                to->between[i] = keep_text(aTHX_ r, newSVpvn(at, len));
            if (len > 0)
                at += len;
        }
        to->is_plain =
            n == 2
            && !(o->op_private & (OPpMULTICONCAT_APPEND | OPpMULTICONCAT_FAKE))
            && aux[PERL_MULTICONCAT_IX_LENGTHS].ssize <= 0
            && aux[PERL_MULTICONCAT_IX_LENGTHS + 1].ssize <= 0
            && (!aux[PERL_MULTICONCAT_IX_LENGTHS].ssize
                || !aux[PERL_MULTICONCAT_IX_LENGTHS + 1].ssize);
        to->var = pad_var(aTHX_ r, cv, o->op_targ);
        break;
    }
    case OP_ANONCODE:
        to->callee = cSVOPo_sv;
        if (to->callee)
            av_push(r->keep, SvREFCNT_inc_simple_NN(to->callee));
        break;
    case OP_ENTER:
    case OP_LEAVE:
    case OP_LEAVESUB:
    case OP_LEAVESUBLV:
    case OP_LEAVELOOP:
    case OP_LEAVETRY:
    case OP_ITER:
        /* their target, if any, is a number of another kind */
        break;
    default:
        to->var = pad_var(aTHX_ r, cv, o->op_targ);
    }
    to->line = r->line;
    to->file = r->file;
    if (o->op_flags & OPf_KIDS)
        for (from = cUNOPo->op_first; from; from = OpSIBLING(from)) {
            *kid = copy_op(aTHX_ r, cv, from, depth + 1);
            /* the op that starts there is not in the tree, but the one before
             * it leads to it */
            if (last && last->op_type == OP_ENTER && from->op_type == OP_NULL
                && from->op_flags & OPf_KIDS) {
                const OP *const test = cUNOPx(from)->op_first;
                if (test->op_type == OP_AND || test->op_type == OP_OR)
                    (*kid)->body_first =
                        last->op_next == cLOGOPx(test)->op_other;
            }
            last = from;
            kid = &(*kid)->sibling;
            /* each way starts after the test */
            if ((PL_opargs[o->op_type] & OA_CLASS_MASK) == OA_LOGOP) {
                if (from == cUNOPo->op_first)
                    cop_line = r->cop_line;
                else
                    r->cop_line = cop_line;
            }
        }
    /* ref($x || '') is ref($x) */
    if (o->op_type == OP_REF && to->first && to->first->type == OP_NULL
        && to->first->first) {
        op_t *const either = to->first->first, *const or_else =
                                                   either->type == OP_OR
                                                           || either->type
                                                                  == OP_DOR
                                                       ? either->first->sibling
                                                       : NULL;
        if (or_else && !either->sibling && or_else->type == OP_CONST
            && !or_else->is_ref && !or_else->is_list && !or_else->data
            && !or_else->callee) {
            to->first = either->first;
            to->first->sibling = NULL;
        }
    }
    if (o->op_type == OP_LEAVE || o->op_type == OP_LEAVETRY
        || o->op_type == OP_LEAVELOOP)
        r->cop_line = to->cop_line;
    if (o->op_type == OP_MATCH || o->op_type == OP_SUBST || o->op_type == OP_QR
        || o->op_type == OP_SPLIT || o->op_type == OP_TRANS
        || o->op_type == OP_TRANSR)
        copy_pattern(aTHX_ r, cv, o, to, depth);
    if (o->op_type == OP_NULL && to->first && to->first->sibling
        && !to->first->sibling->first && !to->first->sibling->sibling
        && (to->first->sibling->type == OP_TRANS
            || to->first->sibling->type
                   == OP_TRANSR)) { /* the string of a tr is not under it */
        op_t *string = to->first, *tr = string->sibling;
        string->sibling = NULL;
        tr->first = string;
        to->first = tr;
    }
    {
        const op_t *k;
        for (k = to->first; k; k = k->sibling)
            if (k->has_match)
                to->has_match = TRUE;
    }
    /* a statement has its line up to the end of its block, as perl sees it */
    if (!IS_STATEMENT(to) && was_line) {
        r->line = was_line;
        r->file = was_file;
    }
    if (to->first && to->first->type == OP_GV && to->first->callee
        && isGV_with_GP(to->first->callee)) {
        const char sigil = o->op_type == OP_RV2SV || o->op_type == OP_RV2GV
                               ? '$'
                           : o->op_type == OP_RV2AV ? '@'
                           : o->op_type == OP_RV2HV ? '%'
                                                    : 0;
        if (sigil)
            to->var = glob_var(aTHX_ r, (GV *)to->first->callee, sigil);
    }
    if (o->op_type == OP_ENTERITER) {
        /* the variable is the last kid: *_ or *{$x} */
        if (to->var < 0) {
            op_t *k = to->first;
            while (k && k->sibling)
                k = k->sibling;
            if (k && k->type == OP_RV2GV)
                to->var = k->var;
            else if (k && k->type == OP_GV && k->callee
                     && isGV_with_GP(k->callee))
                to->var = glob_var(aTHX_ r, (GV *)k->callee, '$');
        }
    }
    to->in_many = cBOOL(CvCLONE(cv));
    if ((o->op_type == OP_OR || o->op_type == OP_AND) && to->first
        && OP_GIMME(o, G_VOID) != G_VOID)
        test_by_text(to->first);
    /* goto &f is as `return &f` */
    if (o->op_type == OP_GOTO && o->op_flags & OPf_STACKED && to->first
        && (to->first->type == OP_SREFGEN || to->first->type == OP_REFGEN)) {
        op_t *name = to->first->first, *call;
        while (name && (name->type == OP_NULL || name->type == OP_PUSHMARK))
            name = name->type == OP_NULL ? name->first : name->sibling;
        if (name && name->type == OP_RV2CV && !name->sibling) {
            /* perl made a call of it first, and then took that away */
            op_t *in = name->first;
            if (in && in->type == OP_NULL && in->was == OP_LIST)
                for (in = in->first; in && in->sibling; in = in->sibling)
                    NOOP;
            if (in && in->type == OP_NULL && in->was == OP_RV2CV)
                name = in;
            call = TAKE(&r->memory, 1, op_t);
            *call = *to;
            call->type = OP_ENTERSUB;
            call->flags = call->private = 0;
            call->first = name;
            name->type = OP_NULL;
            name->was = OP_RV2CV;
            to->type = OP_RETURN;
            to->is_goto = TRUE;
            to->first = call;
        }
    }
    if (o->op_type == OP_ENTERSUB && to->first) {
        op_t *a = to->first->type == OP_NULL && to->first->was == OP_LIST
                      ? to->first->first
                      : to->first,
             *last;
        const CV *called = NULL;
        const char *pack = "", *name = "";
        if (a && a->type == OP_PUSHMARK)
            a = a->sibling;
        for (last = a; last && last->sibling; last = last->sibling)
            NOOP;
        if (last && last->type == OP_NULL && last->was == OP_RV2CV
            && last->first && last->first->type == OP_GV
            && last->first->callee)
            called = isGV_with_GP(last->first->callee)
                         ? GvCV((GV *)last->first->callee)
                         : (CV *)last->first->callee;
        if (called && CvISXSUB(called) && CvGV(called)
            && GvSTASH(CvGV(called))) {
            pack = HvNAME(GvSTASH(CvGV(called)));
            name = GvNAME(CvGV(called));
        }
        /* perl has an op for the same */
        if (strEQ(pack, "Scalar::Util") && a->sibling == last
            && o->op_flags & OPf_STACKED) {
            static const struct {
                const char *name;
                OPCODE type;
            } SAME[] = {{"blessed", OP_BLESSED},   {"reftype", OP_REFTYPE},
                        {"refaddr", OP_REFADDR},   {"weaken", OP_WEAKEN},
                        {"unweaken", OP_UNWEAKEN}, {"isweak", OP_IS_WEAK}};
            unsigned i;
            for (i = 0; i < C_ARRAY_LENGTH(SAME); i++)
                if (strEQ(name, SAME[i].name)) {
                    to->type = SAME[i].type;
                    to->private = 0;
                    to->flags &= ~OPf_STACKED;
                    to->first = a;
                    a->sibling = NULL;
                }
        }
        to->asks_number = strEQ(pack, "Scalar::Util")
                          && strEQ(name, "looks_like_number")
                          && a->sibling == last && o->op_flags & OPf_STACKED;
        if (strEQ(pack, "List::Util") && strnEQ(name, "reduc", 5))
            sorts = TRUE;
    }
    if ((o->op_type == OP_COND_EXPR || o->op_type == OP_AND
         || o->op_type == OP_OR)
        && to->first && to->first->type == OP_LINESEQ) {
        /* the test of an elsif, whose variables stay */
        to->first->type = OP_NULL;
        to->first->was = OP_NULL;
    }
    if ((o->op_type == OP_EXISTS || o->op_type == OP_DELETE) && to->first)
        to->first->asked_by = o->op_type;
    to->is_join = o->op_type == OP_STRINGIFY && o->op_folded;
    if ((o->op_type == OP_SORT && o->op_private & OPpSORT_INPLACE)
        || (o->op_type == OP_REVERSE && o->op_private & OPpREVERSE_INPLACE)) {
        op_t *array = to->first;
        while (array && array->sibling)
            array = array->sibling;
        /* it still gives its elements */
        if (array)
            array->flags &= ~OPf_REF;
    }
    if ((o->op_type == OP_SORT || sorts) && r->stash) {
        int i;
        to->nmore = 2;
        to->more = TAKE(&r->memory, 2, int);
        for (i = 0; i < 2; i++) {
            GV *gv = gv_fetchpv(
                SvPVX(sv_2mortal(Perl_newSVpvf(
                    aTHX_ "%s::%s", HvNAME(r->stash), i ? "b" : "a"))),
                GV_ADD, SVt_PV);
            /* (perl makes them too, when it sorts) */
            to->more[i] = glob_var(aTHX_ r, gv, '$');
        }
        /* sort name LIST */
        if (o->op_flags & OPf_STACKED && !(o->op_flags & OPf_SPECIAL)) {
            const op_t *k = to->first ? to->first->sibling : NULL;
            const OP *name = OpSIBLING(cUNOPo->op_first);
            while (k && k->type == OP_NULL && k->first) {
                k = k->first;
                name = cUNOPx(name)->op_first;
            }
            if (k && k->type == OP_CONST) {
                SV *full = cSVOPx_sv(name);
                if (!strchr(SvPV_nolen(full), ':'))
                    full = sv_2mortal(Perl_newSVpvf(
                        aTHX_ "%s::%" SVf, HvNAME(r->stash), SVfARG(full)));
                to->callee = (SV *)gv_fetchsv(full, GV_ADD, SVt_PVCV);
                av_push(r->keep, SvREFCNT_inc_simple_NN(to->callee));
            }
        }
    }
    /* iter knows how many more it has */
    if (o->op_type == OP_LEAVELOOP && to->first
        && to->first->type == OP_ENTERITER) {
        const op_t *l = to->first->sibling;
        op_t *enter = to->first;
        int i;
        if (l && l->type == OP_NULL && l->first)
            l = l->first;
        if (l && l->first && l->first->type == OP_ITER && l->first->targ) {
            enter->nmore = (int)l->first->targ;
            enter->more = TAKE(&r->memory, enter->nmore, int);
            for (i = 0; i < enter->nmore; i++)
                enter->more[i] = pad_var(aTHX_ r, cv, enter->targ + 1 + i);
        }
    }
    return to;
}

/* A `use` line is a BEGIN block of a known shape. By now it has run, and only
 * the code of a module had a part in it. */
static value_t value_before(pTHX_ rhei *r, SV *sv, const char *name);

/* It writes to nothing but its own variables. */
static bool
does_nothing(const op_t *o)
{
    const op_t *k;
    switch (o->type) {
    case OP_LEAVESUB:
    case OP_LINESEQ:
    case OP_NEXTSTATE:
    case OP_DBSTATE:
    case OP_NULL:
    case OP_STUB:
    case OP_RETURN:
    case OP_PUSHMARK:
    case OP_CONST:
    case OP_SHIFT:
    case OP_SASSIGN:
    case OP_RV2AV:
    case OP_GV:
        break;
    case OP_PADSV:
        if (o->private & OPpLVAL_INTRO)
            break;
        /* FALLTHROUGH */
    default:
        return FALSE;
    }
    for (k = o->first; k; k = k->sibling)
        if (!does_nothing(k))
            return FALSE;
    return TRUE;
}

static sub_t *
find_sub(const rhei *r, const CV *cv)
{
    sub_t *sub, *found = NULL;
    if (!cv || SvTYPE(cv) != SVt_PVCV || CvISXSUB(cv) || !CvROOT(cv))
        return NULL;
    for (sub = r->subs; sub;
         sub = sub->next) /* the last one, if its address was in use before */
        if (sub->root == CvROOT(cv))
            found = sub;
    return found;
}

/* The sub that was read for cv, also when the program does not reach it. */
static sub_t *
sub_of(pTHX_ const rhei *r, const CV *cv)
{
    sub_t *sub = find_sub(r, cv);
    const OP *root;
    SV **known;
    if (sub || !cv || CvISXSUB(cv) || !CvROOT(cv))
        return sub;
    root = CvROOT(cv);
    known = hv_fetch(r->others, (const char *)&root, sizeof(root), 0);
    return known ? INT2PTR(sub_t *, SvUVX(*known)) : NULL;
}

/* The names in the pad of a sub: its own, and those of the subs around it. */
static void
names_of(pTHX_ rhei *r, sub_t *sub, CV *cv)
{
    PADNAMELIST *names = PadlistNAMES(CvPADLIST(cv));
    PADOFFSET i;
    const PADOFFSET n = PadnamelistMAX(names) + 1;
    sub->owns = TAKE(&r->memory, n, int);
    sub->sees = TAKE(&r->memory, n, int);
    sub->slots = TAKE(&r->memory, 2 * n, int);
    for (i = 1; i < n; i++) {
        PADNAME *name = PadnamelistARRAY(names)[i];
        const int var = name && !(PadnameFLAGS(name) & PADNAMEf_OUR)
                            ? pad_var(aTHX_ r, cv, i)
                            : -1;
        if (var < 0 || PadnamePV(name)[0] == '&')
            continue;
        if (!(CvIsMETHOD(cv) && PadnameIsFIELD(name))) {
            sub->slots[2 * sub->nslots] = (int)i;
            sub->slots[2 * sub->nslots++ + 1] = var;
        }
        if (r->vars[var].is_state) { /* it stays from call to call */
            if (CvCLONE(cv) && !PadnameOUTER(name))
                (void)now_many(r, r->vars[var].own);
            continue;
        }
        /* it gets them from its object */
        if (CvIsMETHOD(cv) && PadnameIsFIELD(name))
            continue;
        if (PadnameOUTER(name))
            sub->sees[sub->nsees++] = var;
        else
            sub->owns[sub->nowns++] = var;
    }
}

static void
add_sub(rhei *r, sub_t *sub)
{
    sub->index = r->nsubs++;
    *r->last_sub = sub;
    r->last_sub = &sub->next;
}

/* The program is what perl reads from its file, but for the subs without a
 * name in a BEGIN block, which has run by now. A sub of a module waits in
 * others, and says why if it cannot be read. */
static void
capture(pTHX_ rhei *r, CV *cv, OP *root, bool is_main, bool is_module,
        bool is_file)
{
    static const char *const BLOCKS[] = {"UNITCHECK", "CHECK", "INIT"};
    const char *name = is_main || is_file ? "" : GvNAME(CvGV(cv));
    sub_t *sub;
    op_t *tree;
    const CV *in;
    unsigned i;
    if (r->gave_up || strEQ(name, "BEGIN"))
        return;
    if (strEQ(name, "__ANON__"))
        for (in = cv; in; in = CvOUTSIDE(in))
            if (CvSPECIAL(in))
                is_module = TRUE;
    r->file = NULL;
    r->line = r->first_line = r->cop_line = 0;
    r->is_method = FALSE;
    ENTER;
    SAVETMPS;
    r->in_module = is_module;
    tree = copy_op(aTHX_ r, cv, root, 0);
    r->in_module = FALSE;
    FREETMPS;
    LEAVE;
    if (r->gave_up && !is_module)
        return;
    r->line = r->first_line;
    sub = TAKE(&r->memory, 1, sub_t);
    if (r->gave_up) {
        sub->cannot = keep_text(aTHX_ r, r->gave_up);
        r->gave_up = NULL;
        Zero(tree, 1, op_t);
        tree->type = OP_LEAVESUB;
        tree->var = -1;
    }
    sub->from = r->compiling;
    sub->root = root;
    sub->stash = CvSTASH(cv);
    /* (the sub that perl makes for the fields has no flag for it yet) */
    sub->is_method = r->is_method;
    sub->by_args = SvPOK(cv) && strEQ(SvPV_nolen((SV *)cv), "$$");
    sub->name = newSVpv(name, 0);
    av_push(r->keep, sub->name);
    sub->full = newSV(0);
    if (is_file)
        sv_setpv(sub->full, r->file ? r->file : "an empty file");
    else if (!is_main)
        gv_efullname4(sub->full, CvGV(cv), NULL, TRUE);
    av_push(r->keep, sub->full);
    if (tree->type == OP_LEAVESUBLV) {
        tree->type = OP_LEAVESUB;
        sub->gives_places = TRUE;
    }
    sub->tree = tree;
    sub->line = r->first_line;
    sub->file = r->file;
    sub->is_main = is_main;
    sub->is_module = is_module;
    for (i = 0; i < C_ARRAY_LENGTH(BLOCKS); i++)
        if (strEQ(name, BLOCKS[i]))
            sub->is_phase = TRUE;
    if (is_main || is_file)
        sub->cv = cv;
    if (is_file) {
        COP *last = NULL;
        const OP *o = cUNOPx(root)->op_first;
        if (tree->type == OP_LEAVEEVAL)
            tree->type = OP_LEAVESUB;
        av_push(r->keep, SvREFCNT_inc_simple_NN((SV *)cv));
        for (o = o && o->op_flags & OPf_KIDS ? cUNOPx(o)->op_first : NULL; o;
             o = OpSIBLING(o))
            if (OP_TYPE_IS_OR_WAS(o, OP_NEXTSTATE)
                || OP_TYPE_IS_OR_WAS(o, OP_DBSTATE))
                last = (COP *)o;
        if (last) {
            COP *was = PL_curcop;
            PL_curcop = last;
            sub->is_true = FEATURE_MODULE_TRUE_IS_ENABLED;
            PL_curcop = was;
        }
        sub->is_file = TRUE;
        /* perl frees it, and may use that place again */
        sub->root = NULL;
    }
    if (!sub->cannot)
        names_of(aTHX_ r, sub, cv);
    if (r->gave_up)
        return;
    if (is_file)
        r->compiled = sub;
    else if (is_module)
        (void)hv_store(r->others, (const char *)&root, sizeof(root),
                       newSVuv(PTR2UV(sub)), 0);
    else
        add_sub(r, sub);
}

/* ---- states: what each thing has at one point of the program, and what to do
 * on the way out of the open scopes. What things have is a tree by the bits of
 * their numbers. A tree is never changed, so states share what is the same. */

typedef struct {
    atom part;
    set_t cells;
} part_t;
/* the parts of an array are 0 .. n-1, those of a hash in order */
typedef struct {
    U32 n;
    set_t rest;
    UV mask; /* or 0, until a tree has it */
    part_t at[1];
} shape;
#define MOST_AT 64 /* so many positions are kept apart */
#define MOST_KEYS 1024
#define LOCAL_ANY (~(U32)0)

/* bit: the first that differs below, or 0 for a leaf */
struct node {
    U32 bit;
    atom key;
    const node *kid[2];
    UV mask; /* of a branch */
};
typedef struct leaf {
    node node;
    /* of a cell; or the set that a name leads to */
    value_t v;
    /* what it is blessed into, with ABSENT if it may not be */
    set_t classes;
    /* of a BY_WRITE cell: what was there once, which perl may have made it for
     * good when it was read */
    set_t bound;
    const shape *shape; /* of an array or a hash */
} leaf;

typedef struct undo {
    struct undo *next; /* the one opened before it */
    /* how many there are, with this one. All that one `local` of a part opened
     * count as one: by is its op, and more says that the next is of it too.
     * They are in order, the last holder and part first. */
    int depth;
    const op_t *by;
    bool more;
    /* a name that leads to `was` again. Nothing: it leads nowhere */
    atom name;
    /* or a part of a container that has `was` again */
    atom holder, part;
    op_t *block; /* or a defer block, which runs */
    set_t was;
    bool maybe; /* it was opened on some way only */
} undo;
#define DEPTH(s) ((s)->undo ? (s)->undo->depth : 0)

/* What a test found out about what is read by one path, such as the one key of
 * any of several hashes. It holds until something on the path is written. */
typedef struct fact {
    struct fact *next;
    atom path;
    set_t cells, needs;
    value_t v;
} fact;

/* dead: nothing comes here */
typedef struct {
    bool dead;
    undo *undo;
    const node *map;
    const fact *facts;
} state;

/* What an op gives. An entry is a value, or cells that are read when their
 * operator runs and not before. */
typedef struct {
    value_t v;
    set_t cells;
    /* v was read from the cells. A write to them that comes later adds to it
     */
    bool fixed;
    bool mixed; /* v may be from somewhere else too */
} entry;
static const entry NO_ENTRY;

/* A list: at[i] is what position i may have. The first `always` are always
 * there. After the last may come any number more, with rest[0] at n, n+2 and
 * so on, and rest[1] between them. */
/* parity: 1 if it may be even, 2 odd */
typedef struct {
    U32 n, always;
    bool more;
    U8 parity;
    entry rest[2];
    entry at[MOST_LIST];
} list_t;

typedef struct item {
    struct item *next;
    enum { ONE, PAIRS, LIST } kind;
    entry e;   /* of ONE */
    atom path; /* where it was read, if that has a name */
    /* and when. Once something on the path was written, it names another place
     */
    UV born;
    set_t needs; /* the things on that path */
    set_t via;   /* those before its end */
    /* the container that the cell is in, if there is just one */
    atom holder, part;
    const shape *pairs; /* the keys and values of a hash */
    /* what those values were, with that of the rest last. NULL: read them */
    value_t *settled;
    list_t *list;
} item;
typedef struct {
    item *first, *last;
} items;
static const items NOTHING;

/* what is held while something else runs */
struct pin {
    pin *up;
    const items *is;
    int n;
};

/* A loop, an eval or a sub that is open, or a defer block that runs, with the
 * states that leave it on each way */
struct frame {
    frame *up;
    enum { SUB, IN_LOOP, EVAL, DEFER, SORT } kind;
    /* an EVAL from which `return` leaves the sub */
    bool is_try;
    const char *label;
    int depth;
    state *next, *last, *redo, *dies, *out;
    bool gives;
    /* what it gives may be written to: `list` has it, also for a scalar */
    bool places;
    value_t scalar;
    list_t *list;
    /* the last that came to dies, as many come one after another with the same
     */
    const node *died_with;
    const undo *died_at;
    bool called_again; /* a sub that calls itself */
    /* the last match before a loop, to which `next` goes back */
    set_t matched;
};

/* A call that is open. If the sub calls itself, the inner calls come into the
 * same state as this one. */
struct run {
    state *in;
    frame f;
    int want;
    const undo *base; /* what is undone after it */
    pin *pins;
    UV began;  /* when it was read first */
    bool again;
    bool is_read; /* a shared one, now */
    /* code that perl calls at any time calls it too */
    bool by_late;
    /* by the index of each sub: it calls that, or what it calls does */
    U8 *enters;
    /* it was read once */
    bool was_tried;
    /* a shared one: what it writes, in any state */
    atom *written;
    U32 nwritten, cap_written;
    U32 nstored;    /* so many of them got a value, and were not made anew */
    U8 *is_written; /* by the number of the atom. 2: it is one of those */
    U32 cap_is_written;
    /* a shared one: those that it called when it was read, and when it was
     * read last, got more, and gave more */
    struct run **uses;
    U32 nuses, cap_uses;
    UV read_at, got_at, gave_at;
    /* one of the same sub, for another context */
    struct run *up;
    /* what it reads, and the reading that waits for it */
    const sub_t *sub;
    struct run *outer;
};

/* What a sub did in one call, for other calls that find the same. It has what
 * the sub read and what it left there. Another thing in the place of one that
 * came in is as good, if it has the same in all that was read: see
 * call_fits. */
enum {
    WAS_READ = 1,
    REST_READ = 2, /* all but its value */
    /* the sub made it. What was there was in use, was not, or was gone */
    WAS_IN_USE = 4,
    WAS_IDLE = 8,
    WAS_GONE = 16,
    WAS_WRITTEN = 32
};
typedef struct {
    atom a;
    U8 how;
    /* what it was when the sub first came to it */
    bool many, taken, passed, shown, weak, fixed, deferred;
    /* and what it was first at the end */
    bool gets_taken, gets_weak, gets_fixed, gets_deferred;
    bool gets_value; /* see stores */
    const leaf *had; /* all that it had while the sub ran, or NULL */
} told_t;
/* What the sub did that no state shows, as it is of its caller or has things
 * of it. */
typedef struct {
    enum {
        IS_READ_BY,
        IS_SAID_OF,
        IS_FINE,
        HAS_LINE,
        IS_THROWN,
        HAS_MATCHED,
        GETS_CLASS
    } what;
    op_t *k;
    value_t v;
    SV *text;
    line_t line;
    bool any;
} deed;
typedef struct summary {
    struct summary *next;
    int want;
    bool places, is_caught, is_pinned;
    U32 many_turn;
    U32 objects; /* how many there were when it looked at them all, or 0 */
    told_t *told; /* in the order of their numbers */
    U32 n;
    deed *deeds;
    U32 ndeeds;
    const node *in, *out, *dies;
    bool gives;
    value_t scalar;
    list_t *list;
} summary;

/* and while that sub is read */
struct teller {
    struct teller *next; /* of those that wait for another sub */
    const node *in;
    const frame *frame;
    U32 objects; /* see summary */
    bool fails; /* it did what a summary cannot say */
    bool aged;
    /* told[at[a] - 1] is of atom a */
    U32 *at, cap_at;
    told_t *told;
    U32 n, cap;
    deed *deeds;
    U32 ndeeds, cap_deeds;
};

/* Each summary is held against following the call too: perl Makefile.PL
 * DEFINE=-DHOLD_SUMMARIES */
#ifdef HOLD_SUMMARIES
#define HOLDS TRUE
#else
#define HOLDS FALSE
#endif
#ifndef MOST_SUMMARIES /* (DEFINE=-DMOST_SUMMARIES=0 follows each call) */
#define MOST_SUMMARIES 16
#endif
/* a sub of which that often none could be made gets none */
#define MOST_FAILS 4

static items op(pTHX_ rhei *r, state *s, op_t *o);

/* -- trees */

static const leaf *
find(const node *n, atom key)
{
    while (n && n->bit)
        n = n->kid[cBOOL(key & n->bit)];
    return n && n->key == key ? (const leaf *)n : NULL;
}

/* The summary that is made says this of an atom too. */
static void
tell(const rhei *r, atom a, U8 how)
{
    teller *t = r->telling;
    told_t *it;
    if (t->fails)
        return;
    if (a >= t->cap_at) {
        const U32 was = t->cap_at;
        t->cap_at = a * 2 + 512;
        Renew(t->at, t->cap_at, U32);
        Zero(t->at + was, t->cap_at - was, U32);
    }
    if (!t->at[a]) {
        if (t->n == t->cap) {
            t->cap = t->cap * 2 + 64;
            Renew(t->told, t->cap, told_t);
        }
        it = &t->told[t->n++];
        t->at[a] = t->n;
        it->a = a;
        it->how = 0;
        it->many = r->atoms[a].many;
        it->taken = r->atoms[a].taken;
        it->passed = r->atoms[a].passed;
        it->shown = r->atoms[a].shown;
        it->weak = r->atoms[a].weak;
        it->fixed = r->atoms[a].fixed;
        it->deferred = r->atoms[a].deferred;
        it->gets_value = FALSE;
        it->had = NULL;
    }
    t->told[t->at[a] - 1].how |= how;
}

static bool
was_told(const teller *t, atom a, U8 how)
{
    return a < t->cap_at && t->at[a] && t->told[t->at[a] - 1].how & how;
}

static const leaf *meet_leaves(pTHX_ rhei *r, const leaf *a, const leaf *b);

/* It has this leaf, for a while at least. */
static void
tell_had(pTHX_ rhei *r, const leaf *l)
{
    teller *const t = r->telling;
    const bool grew = r->grew, widen = r->widen;
    told_t *it;
    if (t->fails)
        return;
    tell(r, l->node.key, WAS_WRITTEN);
    it = &t->told[t->at[l->node.key] - 1];
    r->widen = FALSE;
    r->telling = NULL;
    it->had = it->had ? meet_leaves(aTHX_ r, it->had, l) : l;
    r->telling = t;
    r->grew = grew;
    r->widen = widen;
}

static void
tell_deed(pTHX_ rhei *r, int what, op_t *k, value_t v, SV *text, line_t line,
          bool any)
{
    teller *const t = r->telling;
    deed *d;
    U32 i;
    if (!t || t->fails)
        return;
    if (what == IS_READ_BY)
        for (i = 0; i < t->ndeeds; i++)
            if (t->deeds[i].what == IS_READ_BY && t->deeds[i].k == k) {
                t->deeds[i].v.type |= v.type;
                return;
            }
    if (t->ndeeds == t->cap_deeds) {
        t->cap_deeds = t->cap_deeds * 2 + 16;
        Renew(t->deeds, t->cap_deeds, deed);
    }
    d = &t->deeds[t->ndeeds++];
    d->what = what;
    d->k = k;
    d->v = v;
    d->text = text ? keep_text(aTHX_ r, newSVsv(text)) : NULL;
    d->line = line;
    d->any = any;
}

/* It was looked for, and l was found. */
static void
tell_read(const rhei *r, atom a, const leaf *l, U8 how)
{
    teller *t = r->telling;
    /* what the sub itself put there says nothing of what came in */
    if (!t->aged && was_told(t, a, WAS_WRITTEN) && l != find(t->in, a))
        return;
    if (t->aged) {
        atom of = a;
        while (r->atoms[of].how == BY_PART)
            of = (atom)r->atoms[of].a;
        /* it had another number when it came in */
        if (r->atoms[of].how == BY_OLD
            && was_told(t, (atom)r->atoms[of].a, WAS_IN_USE))
            t->fails = TRUE;
    }
    tell(r, a, how);
}

/* What the state has for it. Whatever a rule finds out about a state comes
 * from here. */
static const leaf *
leaf_at(const rhei *r, const state *s, atom key)
{
    const leaf *l = find(s->map, key);
    if (r->telling)
        tell_read(r, key, l, WAS_READ);
    return l;
}

static UV
mask_of(const rhei *r, const node *n)
{
    const leaf *l = (const leaf *)n;
    UV mask;
    if (n->bit)
        return n->mask;
    mask = mask_of_atom(r, n->key) | r->sets[l->v.set].mask
           | r->sets[l->bound].mask;
    if (l->shape) {
        if (!l->shape->mask) {
            UV all = r->sets[l->shape->rest].mask;
            U32 i;
            for (i = 0; i < l->shape->n; i++)
                all |= r->sets[l->shape->at[i].cells].mask;
            ((shape *)l->shape)->mask = all;
        }
        mask |= l->shape->mask;
    }
    return mask;
}

static const node *
branch_of(pTHX_ rhei *r, U32 bit, atom key, const node *zero, const node *one)
{
    node *n = TAKE(&r->scratch, 1, node);
    n->bit = bit;
    n->key = key & ~(bit | (bit - 1));
    n->kid[0] = zero;
    n->kid[1] = one;
    n->mask = mask_of(r, zero) | mask_of(r, one);
    return n;
}

/* From here on only this state has the branches that are made, until its map
 * goes somewhere else. So those can change, and many writes in a row need no
 * new branches each. */
static void
edit_map(pTHX_ rhei *r)
{
    if (!r->scratch)
        (void)take(aTHX_ &r->scratch, 0);
    r->edits = r->scratch;
    r->edits_from = r->scratch->used;
}

static bool
is_new(const rhei *r, const node *n)
{
    const chunk *b;
    if (!r->edits)
        return FALSE;
    for (b = r->scratch;; b = b->next) {
        if ((const char *)n > (const char *)b
            && (const char *)n < (const char *)b + b->size)
            return b != r->edits
                   || (size_t)((const char *)n - (const char *)b)
                          >= r->edits_from;
        if (b == r->edits)
            return FALSE;
    }
}

/* The branch n with another kid. */
static const node *
with_kid(pTHX_ rhei *r, const node *n, int side, const node *kid)
{
    if (is_new(r, n)) {
        node *own = (node *)n;
        own->kid[side] = kid;
        own->mask = mask_of(r, n->kid[0]) | mask_of(r, n->kid[1]);
        return n;
    }
    return side ? branch_of(aTHX_ r, n->bit, n->key, n->kid[0], kid)
                : branch_of(aTHX_ r, n->bit, n->key, kid, n->kid[1]);
}

#define UNDER(n, k) (((k) & ~((n)->bit | ((n)->bit - 1))) == (n)->key)

/* Two trees that share no key. */
static const node *
fork_of(pTHX_ rhei *r, const node *a, const node *b)
{
    U32 bit = a->key ^ b->key;
    bit |= bit >> 1;
    bit |= bit >> 2;
    bit |= bit >> 4;
    bit |= bit >> 8;
    bit |= bit >> 16;
    bit ^= bit >> 1;
    return b->key & bit ? branch_of(aTHX_ r, bit, a->key, a, b)
                        : branch_of(aTHX_ r, bit, a->key, b, a);
}

static const node *
with_leaf(pTHX_ rhei *r, const node *n, const leaf *l)
{
    const atom key = l->node.key;
    if (!n || (!n->bit && n->key == key))
        return &l->node;
    if (!n->bit || !UNDER(n, key))
        return fork_of(aTHX_ r, n, &l->node);
    {
        const int side = cBOOL(key & n->bit);
        return with_kid(aTHX_ r, n, side,
                        with_leaf(aTHX_ r, n->kid[side], l));
    }
}

static bool
same_shape(const shape *a, const shape *b)
{
    return a == b
           || (a && b && a->n == b->n && a->rest == b->rest
               && memEQ(a->at, b->at, a->n * sizeof(part_t)));
}

static bool
same_leaf(const leaf *a, const leaf *b)
{
    return a == b
           || (a->v.type == b->v.type && a->v.set == b->v.set
               && a->classes == b->classes && a->bound == b->bound
               && same_shape(a->shape, b->shape));
}

static const node *
without_leaf(pTHX_ rhei *r, const node *n, atom key)
{
    const node *kid;
    int side;
    if (!n)
        return NULL;
    if (!n->bit)
        return n->key == key ? NULL : n;
    side = cBOOL(key & n->bit);
    kid = without_leaf(aTHX_ r, n->kid[side], key);
    if (kid == n->kid[side] && !is_new(r, kid))
        return n;
    if (!kid)
        return n->kid[!side];
    return with_kid(aTHX_ r, n, side, kid);
}

static shape *
new_shape(pTHX_ rhei *r, U32 n)
{
    shape *s =
        (shape *)take(aTHX_ &r->scratch, sizeof(shape) + n * sizeof(part_t));
    s->n = n;
    return s;
}

static set_t
maybe_not(pTHX_ rhei *r, set_t cells)
{
    return both(aTHX_ r, cells, just(aTHX_ r, ABSENT));
}

/* Two arrays: positions that one of them does not have may be absent, or come
 * from its rest. */
static const shape *
meet_arrays(pTHX_ rhei *r, const shape *a, const shape *b)
{
    const U32 most = a->n > b->n ? a->n : b->n, n = r->widen ? a->n : most;
    shape *to = new_shape(aTHX_ r, n);
    U32 i;
    bool same = n == a->n;
    to->rest = both(aTHX_ r, a->rest, b->rest);
    for (i = 0; i < most; i++) {
        const set_t mine = i < a->n  ? a->at[i].cells
                           : a->rest ? maybe_not(aTHX_ r, a->rest)
                                     : just(aTHX_ r, ABSENT);
        const set_t its = i < b->n  ? b->at[i].cells
                          : b->rest ? maybe_not(aTHX_ r, b->rest)
                                    : just(aTHX_ r, ABSENT);
        const set_t all = both(aTHX_ r, mine, its);
        if (i < n) {
            to->at[i].part = i;
            to->at[i].cells = all;
            if (i < a->n && all != a->at[i].cells)
                same = FALSE;
        }
        else
            to->rest = both(aTHX_ r, to->rest, without(aTHX_ r, all, ABSENT));
    }
    if (same && to->rest == a->rest) { /* it is so most of the time */
        untake(r->scratch, to);
        return a;
    }
    return to;
}

static const shape *
meet_hashes(pTHX_ rhei *r, const shape *a, const shape *b)
{
    shape *to = new_shape(aTHX_ r, a->n + b->n);
    const set_t a_rest = maybe_not(aTHX_ r, a->rest),
                b_rest = maybe_not(aTHX_ r, b->rest);
    U32 i = 0, j = 0, n = 0;
    bool same = TRUE;
    to->rest = both(aTHX_ r, a->rest, b->rest);
    while (i < a->n || j < b->n) {
        part_t p;
        if (j == b->n || (i < a->n && a->at[i].part < b->at[j].part)) {
            p = a->at[i++];
            p.cells = both(aTHX_ r, p.cells, b_rest);
            if (p.cells != a->at[i - 1].cells)
                same = FALSE;
        }
        else if (i == a->n || b->at[j].part < a->at[i].part) {
            p = b->at[j++];
            p.cells = both(aTHX_ r, p.cells, a_rest);
            same = FALSE;
        }
        else {
            p = a->at[i++];
            p.cells = both(aTHX_ r, p.cells, b->at[j++].cells);
            if (p.cells != a->at[i - 1].cells)
                same = FALSE;
        }
        to->at[n++] = p;
    }
    to->n = n;
    if (same && to->rest == a->rest) { /* it is so most of the time */
        untake(r->scratch, to);
        return a;
    }
    return to;
}

static set_t
meet_classes(pTHX_ rhei *r, set_t a, set_t b)
{
    return a == b ? a
                  : both(aTHX_ r, both(aTHX_ r, a, b),
                         a && b ? 0 : just(aTHX_ r, ABSENT));
}

static const leaf *
meet_leaves(pTHX_ rhei *r, const leaf *a, const leaf *b)
{
    leaf l = *a, *to;
    if (a == b)
        return a;
    l.v = join(aTHX_ r, a->v, b->v);
    l.classes = meet_classes(aTHX_ r, a->classes, b->classes);
    l.bound = both(aTHX_ r, a->bound, b->bound);
    if (a->shape && b->shape && a->shape != b->shape)
        l.shape = (r->atoms[a->node.key].kind == ARRAY
                       ? meet_arrays
                       : meet_hashes)(aTHX_ r, a->shape, b->shape);
    if (l.v.type == a->v.type && l.v.set == a->v.set && l.classes == a->classes
        && l.bound == a->bound && l.shape == a->shape)
        return a;
    to = TAKE(&r->scratch, 1, leaf);
    *to = l;
    r->grew = TRUE;
    return to;
}

/* What only one of two ways has. Its names may lead nowhere, then. */
static const node *
only(pTHX_ rhei *r, const node *n)
{
    if (!n)
        return NULL;
    if (r->telling && !n->bit) {
        tell_read(r, n->key, (const leaf *)n, WAS_READ);
        tell_read(r, n->key, NULL, WAS_READ);
    }
    if (n->bit) {
        const node *zero = only(aTHX_ r, n->kid[0]),
                   *one = only(aTHX_ r, n->kid[1]);
        return zero == n->kid[0] && one == n->kid[1]
                   ? n
                   : branch_of(aTHX_ r, n->bit, n->key, zero, one);
    }
    if (r->atoms[n->key].kind == NAME) {
        const leaf *l = (const leaf *)n;
        const set_t s = maybe_not(aTHX_ r, l->v.set);
        if (s != l->v.set) {
            leaf *to = TAKE(&r->scratch, 1, leaf);
            *to = *l;
            to->v.set = s;
            r->grew = TRUE;
            return &to->node;
        }
    }
    return n;
}

static const node *
new_to(pTHX_ rhei *r, const node *n)
{
    if (n)
        r->grew = TRUE;
    return only(aTHX_ r, n);
}

static const node *
meet_maps(pTHX_ rhei *r, const node *a, const node *b)
{
    if (a == b)
        return a;
    if (!a)
        return new_to(aTHX_ r, b);
    if (!b)
        return only(aTHX_ r, a);
    if (a->bit == b->bit && a->key == b->key) {
        const node *zero, *one;
        if (!a->bit) {
            if (r->telling) {
                tell_read(r, a->key, (const leaf *)a, WAS_READ);
                tell_read(r, a->key, (const leaf *)b, WAS_READ);
            }
            return &meet_leaves(aTHX_ r, (const leaf *)a, (const leaf *)b)
                        ->node;
        }
        zero = meet_maps(aTHX_ r, a->kid[0], b->kid[0]);
        one = meet_maps(aTHX_ r, a->kid[1], b->kid[1]);
        return zero == a->kid[0] && one == a->kid[1]
                   ? a
                   : branch_of(aTHX_ r, a->bit, a->key, zero, one);
    }
    if (a->bit > b->bit && UNDER(a, b->key)) {
        const int side = cBOOL(b->key & a->bit);
        const node *kid[2];
        kid[side] = meet_maps(aTHX_ r, a->kid[side], b);
        kid[!side] = only(aTHX_ r, a->kid[!side]);
        return kid[0] == a->kid[0] && kid[1] == a->kid[1]
                   ? a
                   : branch_of(aTHX_ r, a->bit, a->key, kid[0], kid[1]);
    }
    if (b->bit > a->bit && UNDER(b, a->key)) {
        const int side = cBOOL(a->key & b->bit);
        const node *kid[2];
        kid[side] = meet_maps(aTHX_ r, a, b->kid[side]);
        kid[!side] = new_to(aTHX_ r, b->kid[!side]);
        return branch_of(aTHX_ r, b->bit, b->key, kid[0], kid[1]);
    }
    a = only(aTHX_ r, a);
    return fork_of(aTHX_ r, a, new_to(aTHX_ r, b));
}

/* -- what one thing has */

static set_t
cells_of_part(pTHX_ rhei *r, const state *s, atom holder, atom part);
static set_t cells_in(pTHX_ rhei *r, const state *s, atom holder);

/* All that code which nobody can read was given. A reference to nobody knows
 * what may lead to each of them, so a cell does not repeat them: wide() adds
 * them as it is read, and tight() leaves them out as it is written. They only
 * become more, so what was left out once is always there again. */
static set_t
given_away(pTHX_ rhei *r, const state *s)
{
    const leaf *l = leaf_at(r, s, WORLD);
    return l ? texts_only(aTHX_ r, l->v.set, FALSE) : 0;
}

static value_t
wide(pTHX_ rhei *r, const state *s, value_t v)
{
    const set_t away = v.type & WILD ? given_away(aTHX_ r, s) : 0;
    if (away) {
        v.set = both(aTHX_ r, v.set, away);
        v.type |= REF_;
    }
    return v;
}

static value_t
tight(pTHX_ rhei *r, const state *s, value_t v)
{
    const set_t away = v.type & WILD && v.set ? given_away(aTHX_ r, s) : 0;
    if (away == v.set)
        v.set = 0;
    else if (away) {
        const members m = r->sets[v.set];
        atom few[64], *some = few;
        U32 i, n = 0;
        if (m.n > 64)
            Newx(some, m.n, atom);
        for (i = 0; i < m.n; i++)
            if (!has_atom(r, away, m.at[i]))
                some[n++] = m.at[i];
        if (n != m.n)
            v.set = set_of(aTHX_ r, some, n);
        if (some != few)
            Safefree(some);
    }
    if (away && !texts_only(aTHX_ r, v.set, FALSE))
        v.type &= ~REF_;
    return v;
}

/* The value of $1 and so on: what the last match gives it, whichever that was.
 * which: the number of the group, or 0 for the whole of it, and what is before
 * and after it. */
#define LAST_GROUP 0x7FFFFFFF
#define ANY_GROUP 0x7FFFFFFE
#define NAMED 0x80000000 /* with the number of the atom of its name */

static value_t
captured(pTHX_ const rhei *r, const state *s, U32 which)
{
    const leaf *l = leaf_at(r, s, MATCHED);
    type_t t = l ? NONE : UNDEF;
    bool is_clean = TRUE;
    U32 i, k, j;
    atom m;
    /* the undef of a group that the pattern has not, or may pass over, is one
     * that the program wrote */
    if (l)
        EACH (r, l->v.set, i, m) {
            const pattern *p =
                m == ABSENT || m == WORLD
                    ? NULL
                    : (INT2PTR(const op_t *, r->atoms[m].a))->pat;
            if (m == ABSENT)
                t |= UNDEF;
            else if (!which)
                t |= STR;
            else if (!p || !p->known || which == ANY_GROUP)
                t |= STR | UNDEF;
            else if (which == LAST_GROUP)
                t |= !p->n ? UNDEF
                     : p->sure & ~(UV)1
                             & (((UV)2 << (p->n < 62 ? p->n : 62)) - 1)
                         ? STR
                         : STR | UNDEF;
            else if (which & NAMED) {
                type_t it = UNSET;
                for (k = 0; k < p->nnames; k++)
                    if (sv_eq(p->names[k].name,
                              r->atoms[which & ~NAMED].text)) {
                        it = STR | UNSET;
                        for (j = 0; j < p->names[k].n; j++)
                            if (IS_SURE(p, (U32)p->names[k].at[j]))
                                it = STR;
                    }
                t |= it;
            }
            else {
                t |= which > p->n        ? UNSET
                     : IS_SURE(p, which) ? STR
                                         : STR | UNSET;
                if (which < 63 && p->digits >> which & 1)
                    continue;
            }
            is_clean = FALSE;
        }
    if (is_clean && t & STR)
        t |= CLEAN;
    return of_type(t);
}

/* A weak reference may be undef at any time. */
static value_t
if_weak(const rhei *r, atom cell, value_t v)
{
    while (r->atoms[cell].how == BY_OLD)
        cell = (atom)r->atoms[cell].a;
    if (r->atoms[cell].weak && v.type & REFS)
        v.type |= UNDEF;
    return v;
}

static value_t
content(pTHX_ rhei *r, const state *s, atom cell)
{
    const leaf *l;
    if (cell == ABSENT)
        return of_type(UNDEF);
    if (r->apart && find(r->outside, cell))
        return of_type(ANY);
    if (r->atoms[cell].how == BY_MATCH)
        return captured(aTHX_ r, s, r->atoms[cell].b);
    l = leaf_at(r, s, cell);
    /* what is there now, as another argument may have put something there */
    if (r->atoms[cell].how == BY_WRITE) {
        set_t all = both(aTHX_ r, just(aTHX_ r, cell), l ? l->bound : 0), was;
        value_t v = l ? l->v : of_type(UNDEF);
        U32 i;
        atom c;
        /* (one of them may lead to another) */
        do {
            was = all;
            EACH (r, was, i, c)
                if (r->atoms[c].how == BY_WRITE) {
                    const atom holder = (atom)r->atoms[c].a,
                               part = r->atoms[c].b;
                    const leaf *at = leaf_at(r, s, c);
                    all = both(aTHX_ r, all,
                               part == THE_REST
                                   ? cells_in(aTHX_ r, s, holder)
                                   : cells_of_part(aTHX_ r, s, holder, part));
                    if (at)
                        all = both(aTHX_ r, all, at->bound);
                }
        } while (all != was);
        EACH (r, all, i, c)
            if (c != cell) {
                const leaf *there = c == ABSENT ? NULL : leaf_at(r, s, c);
                v = join(aTHX_ r, v, there ? there->v : of_type(UNDEF));
            }
        return if_weak(r, cell, wide(aTHX_ r, s, v));
    }
    /* (there may be no older one) */
    return l ? cell == WORLD ? l->v : if_weak(r, cell, wide(aTHX_ r, s, l->v))
             : of_type(r->atoms[cell].how == BY_OLD ? NONE : UNDEF);
}

/* What a shared sub, or what it calls, puts, moves or takes away. */
static void
wrote(pTHX_ rhei *r, atom key)
{
    run *of = r->writer;
    if (r->telling)
        tell(r, key, WAS_WRITTEN);
    if (!of)
        return;
    if (key >= of->cap_is_written) {
        const U32 was = of->cap_is_written;
        of->cap_is_written = key + 512;
        Renew(of->is_written, of->cap_is_written, U8);
        Zero(of->is_written + was, of->cap_is_written - was, U8);
    }
    if (of->is_written[key])
        return;
    of->is_written[key] = TRUE;
    if (of->nwritten == of->cap_written) {
        of->cap_written = of->cap_written * 2 + 32;
        Renew(of->written, of->cap_written, atom);
    }
    of->written[of->nwritten++] = key;
}

static void
stores(pTHX_ rhei *r, atom key)
{
    run *of = r->writer;
    r->atoms[key].stored = r->now;
    if (r->telling && !r->telling->fails) {
        tell(r, key, WAS_WRITTEN);
        r->telling->told[r->telling->at[key] - 1].gets_value = TRUE;
    }
    if (!of)
        return;
    wrote(aTHX_ r, key);
    if (of->is_written[key] == 2)
        return;
    of->is_written[key] = 2;
    of->nstored++;
}

/* It is written now, also if that changes nothing in its type. */
static void
written_now(pTHX_ rhei *r, atom key)
{
    r->atoms[key].touched = ++r->now;
    wrote(aTHX_ r, key);
}

static void
note(pTHX_ rhei *r, const leaf *l)
{
    const atom key = l->node.key;
    const bool grew = r->grew, widen = r->widen;
    if (r->apart)
        return;
    if (key >= r->cap_ever) {
        const U32 was = r->cap_ever;
        r->cap_ever = key * 2 + 512;
        Renew(r->ever, r->cap_ever, const leaf *);
        Zero(r->ever + was, r->cap_ever - was, const leaf *);
    }
    written_now(aTHX_ r, key);
    if (r->telling)
        tell_had(aTHX_ r, l);
    if (r->ever[key]) {
        r->grew = r->widen = FALSE;
        r->ever[key] = meet_leaves(aTHX_ r, r->ever[key], l);
        if (r->grew)
            r->ever_grew = TRUE;
        r->grew = grew;
        r->widen = widen;
    }
    else {
        r->ever[key] = l;
        r->ever_grew = TRUE;
    }
}

/* From here on code that has no name for these things may get to them. */
static void
show_to_all(rhei *r, set_t s, atom holder)
{
    U32 i;
    if (!s || r->sets[s].shown)
        return;
    if (!holder)
        r->sets[s].shown = TRUE;
    for (i = 0; i < r->sets[s].n; i++) {
        atom_t *a = &r->atoms[r->sets[s].at[i]];
        if (holder && a->how == BY_PART && a->a == holder)
            continue;
        a->shown = TRUE;
        if (a->how == BY_WRITE || a->how == BY_PIECE || a->how == BY_LAST)
            r->atoms[a->a].shown = TRUE;
    }
}

/* Something of a sub that is over with its call: no other code can have it. */
static bool
is_private(const rhei *r, atom a)
{
    while (r->atoms[a].how == BY_PART || r->atoms[a].how == BY_OLD) {
        if (r->atoms[a].passed)
            return TRUE;
        if (r->atoms[a].shown)
            return FALSE;
        if (r->atoms[a].how == BY_PART && r->atoms[a].kind == NAME)
            return FALSE;
        a = (atom)r->atoms[a].a;
    }
    /* what else such code gives a name it takes back at its end */
    if (r->atoms[a].kind == NAME)
        return !r->atoms[a].renamed;
    if (r->atoms[a].passed)
        return TRUE;
    if (r->atoms[a].shown || a == WORLD)
        return FALSE;
    return r->atoms[a].how == BY_OP
           || (r->atoms[a].how == BY_VAR && r->vars[r->atoms[a].a].of_sub
               && !r->vars[r->atoms[a].a].stays);
}

static const leaf *
late_leaf(const rhei *r, atom key)
{
    return key < r->cap_late ? r->late[key] : NULL;
}

static const leaf *
with_late(pTHX_ rhei *r, const leaf *l)
{
    const leaf *late = late_leaf(r, l->node.key);
    const bool grew = r->grew, widen = r->widen;
    if (!late)
        return l;
    r->widen = FALSE;
    {
        const set_t had = l->classes;
        l = meet_leaves(aTHX_ r, l, late);
        /* what is blessed stays so */
        if (had && !has_atom(r, had, ABSENT)
            && has_atom(r, l->classes, ABSENT)) {
            leaf *it = TAKE(&r->scratch, 1, leaf);
            *it = *l;
            it->classes = without(aTHX_ r, l->classes, ABSENT);
            l = it;
        }
    }
    r->grew = grew;
    r->widen = widen;
    return l;
}

static void
leaks(rhei *r, set_t s)
{
    U32 i;
    if (!s)
        return;
    for (i = 0; i < r->sets[s].n; i++) {
        atom_t *a = &r->atoms[r->sets[s].at[i]];
        if (a->passed) {
            a->passed = FALSE;
            a->leaked = r->late_grew = news(r);
        }
    }
}

/* What code writes that perl may call at any time: it may be there from now
 * on, wherever the program is. */
static void
note_late(pTHX_ rhei *r, const leaf *l)
{
    const atom key = l->node.key;
    U32 i;
    if (is_private(r, key))
        return;
    /* no finding elsewhere */
    if (l->v.type & UNSET && r->dying && r->atoms[key].how == BY_PART
        && has_atom(r, r->dying, (atom)r->atoms[key].a)) {
        leaf *it = TAKE(&r->scratch, 1, leaf);
        *it = *l;
        it->v.type = (it->v.type & ~UNSET) | UNDEF;
        l = it;
    }
    leaks(r, l->v.set);
    leaks(r, l->bound);
    if (l->shape)
        for (i = 0; i <= l->shape->n; i++)
            leaks(r, i < l->shape->n ? l->shape->at[i].cells : l->shape->rest);
    if (key >= r->cap_late) {
        const U32 was = r->cap_late;
        r->cap_late = key * 2 + 512;
        Renew(r->late, r->cap_late, const leaf *);
        Zero(r->late + was, r->cap_late - was, const leaf *);
    }
    if (r->late[key]) {
        const leaf *was = r->late[key];
        r->late[key] = NULL;
        {
            const bool grew = r->grew, widen = r->widen;
            r->widen = FALSE;
            r->late[key] = meet_leaves(aTHX_ r, was, l);
            r->grew = grew;
            r->widen = widen;
        }
        if (r->late[key] != was)
            r->late_grew = news(r);
    }
    else {
        r->late[key] = l;
        r->nlate++;
        r->late_grew = news(r);
    }
}

/* perl gives the name of a handler its package. It has undef or a name for one
 * that nobody set. */
static const leaf *
sig_leaf(pTHX_ rhei *r, const leaf *l)
{
    leaf *new = TAKE(&r->scratch, 1, leaf);
    set_t texts;
    U32 i;
    atom a;
    *new = *l;
    new->v = join(aTHX_ r, l->v, of_type(UNDEF));
    new->v = join(aTHX_ r, new->v,
                  of_text(aTHX_ r, newSVpvs_flags("DEFAULT", SVs_TEMP)));
    new->v = join(aTHX_ r, new->v,
                  of_text(aTHX_ r, newSVpvs_flags("IGNORE", SVs_TEMP)));
    texts = texts_only(aTHX_ r, l->v.set, TRUE);
    EACH (r, texts, i, a) {
        SV *text = r->atoms[a].text;
        if (SvCUR(text) && !text_is(aTHX_ text, "DEFAULT")
            && !text_is(aTHX_ text, "IGNORE") && !last_in(aTHX_ text, "::")
            && !last_in(aTHX_ text, "'"))
            new->v = join(aTHX_ r, new->v,
                          of_text(aTHX_ r, sv_2mortal(Perl_newSVpvf(
                                               aTHX_ "main::%" SVf,
                                               SVfARG(text)))));
    }
    return new;
}

static void
put(pTHX_ rhei *r, state *s, const leaf *l)
{
    const atom key = l->node.key;
    const atom_t *a = &r->atoms[key];
    if (r->files && r->following && !r->brings && !a->written)
        r->atoms[key].written = r->shared_grew = news(r);
    if (key != KEPT
        && !(a->kind == NAME && a->how == BY_VAR && !r->vars[a->a].seen
             && r->vars[a->a].pad)) {
        show_to_all(r, l->v.set, 0);
        show_to_all(r, l->bound, 0);
        if (l->shape) {
            U32 i;
            for (i = 0; i < l->shape->n; i++)
                show_to_all(r, l->shape->at[i].cells, key);
            show_to_all(r, l->shape->rest, key);
        }
    }
    if (!a->passed && a->kind != NAME) {
        U32 i;
        leaks(r, l->v.set);
        if (l->shape)
            for (i = 0; i <= l->shape->n; i++)
                leaks(r, i < l->shape->n ? l->shape->at[i].cells
                                         : l->shape->rest);
    }
    if (r->sig && key == r->sig && l->shape) {
        U32 i, k;
        atom c;
        for (i = 0; i <= l->shape->n; i++)
            EACH (r, i < l->shape->n ? l->shape->at[i].cells : l->shape->rest,
                  k, c)
                if (c != ABSENT)
                    r->atoms[c].of_sig = TRUE;
    }
    if (r->atoms[key].of_sig)
        l = sig_leaf(aTHX_ r, l);
    if (r->is_late && !r->quiet) {
        const leaf *it = l;
        if (r->raw) { /* what was there is no news */
            leaf *to = TAKE(&r->scratch, 1, leaf);
            *to = *l;
            to->v = *r->raw;
            it = to;
        }
        note_late(aTHX_ r, it);
    }
    if (r->nlate)
        l = with_late(aTHX_ r, l);
    {
        const leaf *old = find(s->map, key);
        if (!old || !same_leaf(old, l))
            s->map = with_leaf(aTHX_ r, s->map, l);
    }
    wrote(aTHX_ r, key);
    if (!r->quiet)
        note(aTHX_ r, l);
}

/* A cell that was made quietly, as no code can see it before it has its value.
 * Now it has. */
static void
has_value_now(pTHX_ rhei *r, const state *s, atom cell)
{
    const leaf *l = leaf_at(r, s, cell);
    if (!l)
        return;
    if (r->is_late)
        note_late(aTHX_ r, l);
    note(aTHX_ r, l);
}

/* It is there no more, but for what may come at any time. */
static void
lose_leaf(pTHX_ rhei *r, state *s, atom key)
{
    const leaf *late = late_leaf(r, key);
    wrote(aTHX_ r, key);
    s->map = late ? with_leaf(aTHX_ r, s->map, late)
                  : without_leaf(aTHX_ r, s->map, key);
}

/* how: what the one that is there says of the new one */
static leaf *
leaf_for(pTHX_ rhei *r, const state *s, atom key, U8 how)
{
    const leaf *old = s ? find(s->map, key) : NULL;
    leaf *l = TAKE(&r->scratch, 1, leaf);
    if (old)
        *l = *old;
    if (r->telling && s && how)
        tell_read(r, key, old, how);
    l->node.key = key;
    return l;
}

static leaf *
new_leaf(pTHX_ rhei *r, const state *s, atom key)
{
    return leaf_for(aTHX_ r, s, key, WAS_READ);
}

/* A value that code nobody can read gives, or one that may be: nobody knows
 * who wrote it, so nothing is said of it. */
static value_t
from_outside(pTHX_ rhei *r, value_t v)
{
    v.set = texts_only(aTHX_ r, v.set, FALSE);
    v.type = ANY | (v.set ? REF_ : NONE);
    return v;
}

static void
put_value(pTHX_ rhei *r, state *s, atom cell, value_t v)
{
    leaf *l;
    const leaf *old = find(s->map, cell);
    if (r->atoms[cell].how == BY_MATCH)
        return;
    if (!r->is_late && old && old->v.type == v.type && old->v.set == v.set) {
        wrote(aTHX_ r, cell); /* it may be news for another call */
        return;
    }
    if (cell != WORLD)
        v = tight(aTHX_ r, s, v);
    else {
        U32 i;
        atom a;
        EACH (r, v.set, i, a)
            if (r->atoms[a].is_stash)
                give_up(aTHX_ r, "a use of the names of a package");
        v = from_outside(aTHX_ r, v);
    }
    if (!r->is_late && old && old->v.type == v.type && old->v.set == v.set) {
        wrote(aTHX_ r, cell); /* it may be news for another call */
        return;
    }
    l = leaf_for(aTHX_ r, s, cell, REST_READ);
    l->v = v;
    put(aTHX_ r, s, l);
}

static const shape NO_PARTS;

static const shape *
parts(const rhei *r, const state *s, atom container)
{
    const leaf *l = leaf_at(r, s, container);
    return l && l->shape ? l->shape : &NO_PARTS;
}

/* An element of %ENV: perl makes a string of what it gets. */
static bool
in_env(const rhei *r, atom a)
{
    return r->env && r->atoms[a].how == BY_PART && r->atoms[a].a == r->env;
}

static value_t
as_env(value_t v)
{
    return of_type(
        (v.type & ~(REFS | BOOL_ | GLOB | DUAL | LISTED | CLEAN | WORD))
        | STR);
}

static bool
is_old(const rhei *r, const item *i)
{
    U32 k;
    atom a;
    /* what such a sub writes was seen before that */
    if (i->needs && r->joined_at > i->born)
        return TRUE;
    EACH (r, i->needs, k, a)
        if (r->atoms[a].touched > i->born)
            return TRUE;
    return FALSE;
}

/* Facts that need one of these are facts no more. */
static void
forget(pTHX_ rhei *r, state *s, set_t written)
{
    const fact *f, *keep = NULL;
    bool some = FALSE;
    U32 i;
    atom a;
    for (f = s->facts; f; f = f->next)
        EACH (r, written, i, a)
            if (a != ABSENT && has_atom(r, f->needs, a))
                some = TRUE;
    if (!some)
        return;
    for (f = s->facts; f; f = f->next) {
        bool gone = FALSE;
        EACH (r, written, i, a)
            if (a != ABSENT && has_atom(r, f->needs, a))
                gone = TRUE;
        if (!gone) {
            fact *copy = TAKE(&r->scratch, 1, fact);
            *copy = *f;
            copy->next = (fact *)keep;
            keep = copy;
        }
    }
    s->facts = keep;
}

static set_t blur(pTHX_ rhei *r, set_t s);

/* What was known when a call or a block began. After it, all that needs
 * nothing which was written meanwhile is known still. */
typedef struct {
    const fact *facts;
    UV now;
    U32 joined, aged;
    set_t matched;
} knowledge;

static knowledge
known_now(const rhei *r, const state *s)
{
    const leaf *l = leaf_at(r, s, MATCHED);
    const knowledge k = {s->facts, r->now, r->joined, r->aged,
                         l ? l->v.set : 0};
    return k;
}

static void
known_still(pTHX_ rhei *r, state *s, const knowledge *k)
{
    const leaf *l = leaf_at(r, s, MATCHED);
    const fact *f;
    /* what such a sub writes was seen before that */
    if (s->dead || r->joined != k->joined)
        return;
    for (f = k->facts; f; f = f->next) {
        const fact *there = s->facts;
        bool holds = TRUE;
        U32 i;
        atom a;
        EACH (r, f->needs, i, a)
            if (a != MATCHED) {
                if (r->atoms[a].touched > k->now)
                    holds = FALSE;
            }
            else if ((l ? l->v.set : 0) != k->matched)
                holds = FALSE;
            else { /* a match keeps its groups in one place, so the same one
                      writes over them */
                U32 j;
                atom p;
                EACH (r, k->matched, j, p)
                    if (r->atoms[p].touched > k->now
                        || (p == WORLD && r->matched_at > k->now))
                        holds = FALSE;
            }
        while (there && there->path != f->path)
            there = there->next;
        if (holds && !there) {
            fact *copy = TAKE(&r->scratch, 1, fact);
            *copy = *f;
            if (r->aged != k->aged) /* what it leads to may be older now */
                copy->v.set = blur(aTHX_ r, f->v.set);
            copy->next = (fact *)s->facts;
            s->facts = copy;
        }
    }
}

static void
put_shape(pTHX_ rhei *r, state *s, atom container, const shape *to)
{
    leaf *l;
    /* it may still be another of them that changed */
    if (parts(r, s, container) == to && !r->is_late) {
        if (s->facts)
            forget(aTHX_ r, s, just(aTHX_ r, container));
        written_now(aTHX_ r, container);
        return;
    }
    /* an argument may have been read when the part was there */
    if (r->atoms[container].deferred) {
        const shape *was = parts(r, s, container);
        U32 i;
        for (i = 0; i <= was->n; i++) {
            const atom later =
                atom_by(aTHX_ r, BY_WRITE, CELL, container,
                        i < was->n ? was->at[i].part : THE_REST);
            const set_t there =
                without(aTHX_ r,
                        i < was->n ? was->at[i].cells
                                   : cells_in(aTHX_ r, s, container),
                        ABSENT);
            if (!there || !leaf_at(r, s, later))
                continue;
            l = new_leaf(aTHX_ r, s, later);
            if (both(aTHX_ r, l->bound, there) == l->bound)
                continue;
            l->bound = both(aTHX_ r, l->bound, there);
            put(aTHX_ r, s, l);
        }
    }
    l = new_leaf(aTHX_ r, s, container);
    l->shape = to;
    put(aTHX_ r, s, l);
    if (s->facts)
        forget(aTHX_ r, s, just(aTHX_ r, container));
}

static set_t
name_now(const rhei *r, const state *s, atom name)
{
    const leaf *l = leaf_at(r, s, name);
    return l ? l->v.set : 0;
}

/* Does the sub that is read put this name back when it ends? For its callers
 * it does not write it then. (But a named sub in a sub finds what the first
 * call had, and the text of $1 may be another one) */
static bool
is_put_back(const rhei *r, const undo *u, atom name)
{
    if (!r->writer || name <= KEPT || r->atoms[name].how != BY_VAR
        || r->vars[r->atoms[name].a].seen)
        return FALSE;
    for (; u && u->depth > DEPTH(r->writer->in); u = u->next)
        if (u->name == name && !u->maybe)
            return TRUE;
    return FALSE;
}

static void
put_one_name(pTHX_ rhei *r, state *s, atom name, set_t to)
{
    run *const writer = r->writer;
    if (is_put_back(r, s->undo, name))
        r->writer = NULL;
    written_now(aTHX_ r, name);
    /* also for the same ones: it is another of them */
    if (s->facts)
        forget(aTHX_ r, s, just(aTHX_ r, name));
    const leaf *old = find(s->map, name);
    if ((old ? old->v.set : 0) == to)
        NOOP;
    else if (to) {
        leaf *l = leaf_for(aTHX_ r, s, name, 0);
        l->v.set = to;
        put(aTHX_ r, s, l);
    }
    else
        lose_leaf(aTHX_ r, s, name);
    r->writer = writer;
}

/* If its glob was made one with another, it may be a new thing for that too.
 */
static void
put_name(pTHX_ rhei *r, state *s, atom name, set_t to)
{
    const int var = r->atoms[name].how == BY_VAR ? (int)r->atoms[name].a : -1;
    int i;
    put_one_name(aTHX_ r, s, name, to);
    if (var >= 0 && to && r->vars[var].twin)
        for (i = r->vars[var].twin - 1; i != var; i = r->vars[i].twin - 1) {
            const set_t was = name_now(r, s, r->vars[i].key);
            put_one_name(aTHX_ r, s, r->vars[i].key,
                         both(aTHX_ r, was ? was : just(aTHX_ r, ABSENT), to));
        }
}

static void
mark_taken(rhei *r, set_t s)
{
    U32 i;
    for (i = 0; i < r->sets[s].n; i++)
        r->atoms[r->sets[s].at[i]].taken = TRUE;
}

/* -- one atom stands for the last thing that a place made, and its older one
 * for all before that */

static atom
older(pTHX_ rhei *r, atom a)
{
    const atom_t *t = &r->atoms[a];
    if (a <= KEPT || t->kind == TEXT || t->kind == NAME || t->many)
        return a;
    if (t->how == BY_PART) {
        const atom holder = older(aTHX_ r, (atom)t->a);
        t = &r->atoms[a];
        if (holder != (atom)t->a)
            return atom_by(aTHX_ r, BY_PART, t->kind, holder, t->b);
    }
    return atom_by(aTHX_ r, BY_OLD, t->kind, a, t->b);
}

/* With the older ones of its members: some of the things may have become that.
 */
static set_t
blur(pTHX_ rhei *r, set_t s)
{
    U32 i;
    pile to;
    set_t was;
    if (!s)
        return 0;
    if (r->sets[s].blurred_in == r->many_turn)
        return r->sets[s].blurred;
    pile_start(&to);
    for (i = 0; i < r->sets[s].n; i++) {
        const atom a = r->sets[s].at[i], old = older(aTHX_ r, a);
        if (old != a)
            pile_on(aTHX_ &to, &old, 1);
    }
    was = both(aTHX_ r, s, pile_done(aTHX_ r, &to));
    r->sets[s].blurred = was;
    r->sets[s].blurred_in = r->many_turn;
    return was;
}

/* the thing, and the parts that it made */
typedef struct {
    atom a;
    set_t own;
    UV mask;
} aging;

/* The number of what `a` was, once the thing got older. */
static atom
aged(pTHX_ rhei *r, const aging *g, atom a)
{
    if (IS_FOR(&r->atoms[a]) && r->atoms[a].a == g->a) {
        const atom old = older(aTHX_ r, g->a);
        r->atoms[old].deferred = r->atoms[g->a].deferred;
        return atom_by(aTHX_ r, r->atoms[a].how, CELL, old, r->atoms[a].b);
    }
    if (a == g->a || has_atom(r, g->own, a)) {
        const atom old = older(aTHX_ r, a);
        if (r->atoms[a].shown)
            r->atoms[old].shown = TRUE;
        return old;
    }
    return a;
}

static set_t
aged_set(pTHX_ rhei *r, const aging *g, set_t s)
{
    U32 i;
    pile to;
    bool some = FALSE;
    set_t is = s;
    if (!(r->sets[s].mask & g->mask))
        return s;
    if (r->sets[s].aged_in == r->aging_turn)
        return r->sets[s].aged;
    if (r->sets[s].fors) {
        r->work += r->sets[s].n;
        for (i = 0; i < r->sets[s].n && !some; i++)
            some = aged(aTHX_ r, g, r->sets[s].at[i]) != r->sets[s].at[i];
    }
    else {
        r->work += r->sets[g->own].n + 1;
        some = has_atom(r, s, g->a);
        for (i = 0; i < r->sets[g->own].n && !some; i++)
            some = has_atom(r, s, r->sets[g->own].at[i]);
    }
    if (some) {
        pile_start(&to);
        for (i = 0; i < r->sets[s].n; i++) {
            const atom a = aged(aTHX_ r, g, r->sets[s].at[i]);
            pile_on(aTHX_ &to, &a, 1);
        }
        is = pile_done(aTHX_ r, &to);
    }
    r->sets[s].aged = is;
    r->sets[s].aged_in = r->aging_turn;
    return is;
}

static const node *
age_leaves(pTHX_ rhei *r, const aging *g, const node *n, leaf **moved)
{
    if (!n || !(mask_of(r, n) & g->mask))
        return n;
    if (n->bit) {
        const node *zero = age_leaves(aTHX_ r, g, n->kid[0], moved),
                   *one = age_leaves(aTHX_ r, g, n->kid[1], moved);
        if (zero == n->kid[0] && one == n->kid[1])
            return n;
        return !zero  ? one
               : !one ? zero
                      : branch_of(aTHX_ r, n->bit, n->key, zero, one);
    }
    {
        const leaf *l = (const leaf *)n;
        leaf new = *l;
        U32 i;
        new.v.set = aged_set(aTHX_ r, g, l->v.set);
        new.bound = aged_set(aTHX_ r, g, l->bound);
        if (l->shape) {
            shape *copy = NULL;
            const set_t rest = aged_set(aTHX_ r, g, l->shape->rest);
            for (i = 0; i < l->shape->n; i++) {
                const set_t cells =
                    aged_set(aTHX_ r, g, l->shape->at[i].cells);
                if (cells == l->shape->at[i].cells && rest == l->shape->rest)
                    continue;
                if (!copy) {
                    copy = new_shape(aTHX_ r, l->shape->n);
                    Copy(l->shape->at, copy->at, l->shape->n, part_t);
                }
                copy->at[i].cells = cells;
            }
            if (!copy && rest != l->shape->rest)
                copy = new_shape(aTHX_ r, l->shape->n);
            if (copy) {
                copy->rest = rest;
                new.shape = copy;
            }
        }
        new.node.key = aged(aTHX_ r, g, l->node.key);
        if (r->atoms[l->node.key].how == BY_PART
            && r->atoms[l->node.key].kind == NAME) /* what a closure sees */
            if (r->atoms[l->node.key].a == g->a)
                new.node.key =
                    atom_by(aTHX_ r, BY_PART, NAME, older(aTHX_ r, g->a),
                            r->atoms[l->node.key].b);
        if (new.node.key != l->node.key || new.v.set != l->v.set
            || new.bound != l->bound || new.shape != l->shape) {
            leaf *it = TAKE(&r->scratch, 1, leaf);
            *it = new;
            /* what is there already may change too, so this one waits */
            if (new.node.key != l->node.key) {
                it->node.kid[0] = *moved ? &(*moved)->node : NULL;
                *moved = it;
                return NULL;
            }
            note(aTHX_ r, it);
            return &it->node;
        }
        return n;
    }
}

static void undo_in_order(pTHX_ rhei *r, undo *u);

/* What was a, as far as it is still in use, is an older one from here on. */
static void
age(pTHX_ rhei *r, state *s, atom a)
{
    aging g;
    const leaf *of = find(s->map, a);
    const shape *has = of && of->shape ? of->shape : &NO_PARTS;
    const node *map;
    leaf *moved = NULL;
    pin *p;
    undo *u, *copy, **last;
    const fact *f;
    set_t all;
    U32 i, k;
    const bool grew = r->grew;
    const bool is_first = !r->edits;
    teller *const telling = r->telling;
    r->telling = NULL;
    g.a = a;
    g.own = 0;
    for (i = 0; i < has->n; i++)
        for (k = 0; k < r->sets[has->at[i].cells].n; k++) {
            const atom c = r->sets[has->at[i].cells].at[k];
            if (r->atoms[c].how == BY_PART && r->atoms[c].a == a)
                g.own = both(aTHX_ r, g.own, just(aTHX_ r, c));
        }
    EACH (r, has->rest, i, k)
        if (r->atoms[k].how == BY_PART && r->atoms[k].a == a)
            g.own = both(aTHX_ r, g.own, just(aTHX_ r, k));
    all = both(aTHX_ r, g.own, just(aTHX_ r, a));
    g.mask = BIT_OF(a) | r->sets[g.own].mask;
    map = s->map;
    wrote(aTHX_ r, a);
    r->aging_turn++;
    s->map = age_leaves(aTHX_ r, &g, map, &moved);
    if (is_first)
        edit_map(aTHX_ r);
    while (moved) {
        leaf *it = moved;
        const leaf *old = leaf_at(r, s, it->node.key);
        moved = (leaf *)it->node.kid[0];
        it->node.kid[0] = NULL;
        put(aTHX_ r, s, old ? meet_leaves(aTHX_ r, old, it) : it);
    }
    if (is_first)
        r->edits = NULL;
    r->aging_turn++; /* put() may have shown one of them to all */
    for (u = s->undo, last = &copy, copy = NULL; u; u = u->next) {
        undo *new = TAKE(&r->scratch, 1, undo);
        *new = *u;
        new->was = aged_set(aTHX_ r, &g, u->was);
        if (u->holder)
            new->holder = aged(aTHX_ r, &g, u->holder);
        *last = new;
        last = &new->next;
    }
    undo_in_order(aTHX_ r, copy);
    s->undo = copy;
    for (p = r->pins; p;
         p = p->up) /* another way may come here too, where it is not old */
        for (i = 0; i < (U32)p->n; i++) {
            item *it;
            for (it = p->is[i].first; it; it = it->next) {
                it->e.cells = both(aTHX_ r, it->e.cells,
                                   aged_set(aTHX_ r, &g, it->e.cells));
                it->e.v.set = both(aTHX_ r, it->e.v.set,
                                   aged_set(aTHX_ r, &g, it->e.v.set));
                if (it->holder && aged(aTHX_ r, &g, it->holder) != it->holder)
                    it->holder = 0;
                if (it->pairs) {
                    shape *new = new_shape(aTHX_ r, it->pairs->n);
                    new->rest = both(aTHX_ r, it->pairs->rest,
                                     aged_set(aTHX_ r, &g, it->pairs->rest));
                    for (k = 0; k < new->n; k++) {
                        new->at[k] = it->pairs->at[k];
                        new->at[k].cells =
                            both(aTHX_ r, new->at[k].cells,
                                 aged_set(aTHX_ r, &g, new->at[k].cells));
                    }
                    it->pairs = new;
                    if (it->settled)
                        for (k = 0; k <= new->n; k++)
                            it->settled[k].set = both(
                                aTHX_ r, it->settled[k].set,
                                aged_set(aTHX_ r, &g, it->settled[k].set));
                }
                if (it->list)
                    for (k = 0; k < it->list->n + 2; k++) {
                        entry *e = k < it->list->n
                                       ? &it->list->at[k]
                                       : &it->list->rest[k - it->list->n];
                        e->cells = both(aTHX_ r, e->cells,
                                        aged_set(aTHX_ r, &g, e->cells));
                        e->v.set = both(aTHX_ r, e->v.set,
                                        aged_set(aTHX_ r, &g, e->v.set));
                    }
            }
        }
    for (f = s->facts; f; f = f->next)
        if (aged_set(aTHX_ r, &g, f->v.set) != f->v.set
            || aged_set(aTHX_ r, &g, f->cells) != f->cells) {
            s->facts = NULL;
            break;
        }
    forget(aTHX_ r, s, all);
    r->grew = grew;
    r->aged++;
    r->telling = telling;
    /* what the sub wrote is that of the older one now. What it did not write
     * gets older in the state of each caller */
    if (telling) {
        const U32 n = telling->n;
        for (i = 0; i < n; i++) {
            const atom was = telling->told[i].a;
            const leaf *l;
            atom is;
            if (!(telling->told[i].how & WAS_WRITTEN))
                continue;
            is = aged(aTHX_ r, &g, was);
            if (is != was)
                tell(r, is, WAS_WRITTEN | WAS_READ);
            l = find(s->map, is);
            if (l)
                tell_had(aTHX_ r, l);
        }
        telling->aged = TRUE;
    }
}

/* The walk has not met this set yet. */
static bool
first_walk(rhei *r, set_t set)
{
    if (set >= r->seen_sets_size) {
        const U32 size = r->nsets * 2;
        Renew(r->seen_sets, size, U32);
        Zero(r->seen_sets + r->seen_sets_size, size - r->seen_sets_size, U32);
        r->seen_sets_size = size;
    }
    if (!set || r->seen_sets[set] == r->epoch)
        return FALSE;
    r->seen_sets[set] = r->epoch;
    return TRUE;
}

/* Does anything lead to it? A walk from all names, from what is undone later
 * and from what is held now. */
static void
walk_set(pTHX_ rhei *r, const state *s, set_t set)
{
    U32 i, k;
    if (!first_walk(r, set))
        return;
    r->work += r->sets[set].n;
    for (i = 0; i < r->sets[set].n; i++) {
        const atom a = r->sets[set].at[i];
        const leaf *l;
        if (r->atoms[a].kind == TEXT || a == ABSENT || r->seen[a] == r->epoch)
            continue;
        r->seen[a] = r->epoch;
        if (IS_FOR(&r->atoms[a]))
            walk_set(aTHX_ r, s, just(aTHX_ r, (atom)r->atoms[a].a));
        l = leaf_at(r, s, a);
        if (!l)
            continue;
        /* a closure has the variables that it sees */
        if (r->atoms[a].kind == CODE && r->atoms[a].how != BY_SV) {
            const sub_t *sub = r->sub_at[r->atoms[a].b];
            int v;
            for (v = 0; v < sub->nsees; v++)
                walk_set(aTHX_ r, s,
                         name_now(r, s, atom_by(aTHX_ r, BY_PART, NAME, a,
                                             sub->sees[v])));
        }
        walk_set(aTHX_ r, s, l->bound);
        /* shortcut: goes as deep as the longest chain of references, which is
         * that of atoms */
        walk_set(aTHX_ r, s, l->v.set);
        if (l->shape) {
            for (k = 0; k < l->shape->n; k++)
                walk_set(aTHX_ r, s, l->shape->at[k].cells);
            walk_set(aTHX_ r, s, l->shape->rest);
        }
    }
}

/* What such a leaf leads to is in use. */
static bool
is_root(const rhei *r, const state *s, atom key)
{
    const atom_t *t = &r->atoms[key], *of;
    if (t->kind != NAME)
        return key == WORLD;
    if (t->how != BY_PART)
        return TRUE;
    of = &r->atoms[t->a];
    return of->kind == CODE
           && (of->how == BY_SUB || of->how == BY_SV
               || !leaf_at(r, s, (atom)t->a));
}

static void
walk_names(pTHX_ rhei *r, const state *s, const node *n)
{
    if (!n)
        return;
    if (n->bit) {
        walk_names(aTHX_ r, s, n->kid[0]);
        walk_names(aTHX_ r, s, n->kid[1]);
    }
    else if (is_root(r, s, n->key))
        walk_set(aTHX_ r, s, ((const leaf *)n)->v.set);
}

static void
new_walk(rhei *r)
{
    if (r->seen_size < r->natoms) {
        const U32 size = r->natoms * 2;
        Renew(r->seen, size, U32);
        Zero(r->seen + r->seen_size, size - r->seen_size, U32);
        r->seen_size = size;
    }
    r->epoch++;
}

/* The other way: from the thing to what leads to it. Mostly that is near. */
typedef struct {
    UV mask, next; /* of what was found in the last round, and in this one */
    bool some;
} search;

static bool
leads_there(const rhei *r, const search *w, set_t set)
{
    U32 i;
    if (!(r->sets[set].mask & w->mask))
        return FALSE;
    for (i = 0; i < r->sets[set].n; i++) {
        atom a = r->sets[set].at[i];
        if (a == ABSENT || r->atoms[a].kind == TEXT)
            continue;
        while (r->seen[a] != r->epoch && IS_FOR(&r->atoms[a]))
            a = (atom)r->atoms[a].a;
        if (r->seen[a] == r->epoch)
            return TRUE;
    }
    return FALSE;
}

/* One round over the tree. True if a name leads there. */
static bool
search_map(rhei *r, const state *s, search *w, const node *n)
{
    const leaf *l = (const leaf *)n;
    atom from;
    bool leads;
    U32 i;
    if (!n || !(mask_of(r, n) & w->mask))
        return FALSE;
    if (n->bit)
        return search_map(r, s, w, n->kid[0])
               || search_map(r, s, w, n->kid[1]);
    leads = leads_there(r, w, l->v.set);
    if (leads && is_root(r, s, n->key))
        return TRUE;
    from = n->key;
    if (r->atoms[from].kind == NAME) {
        if (!leads || r->atoms[r->atoms[from].a].kind != CODE)
            return FALSE;
        from = (atom)r->atoms[from].a; /* what a closure sees */
    }
    if (r->seen[from] == r->epoch)
        return FALSE;
    leads = leads || leads_there(r, w, l->bound);
    if (!leads && l->shape && l->shape->mask & w->mask) {
        leads = leads_there(r, w, l->shape->rest);
        for (i = 0; i < l->shape->n && !leads; i++)
            leads = leads_there(r, w, l->shape->at[i].cells);
    }
    if (leads) {
        r->seen[from] = r->epoch;
        w->next |= BIT_OF(from);
        w->some = TRUE;
    }
    return FALSE;
}

/* Is it held, or undone later? */
static bool
is_held(const rhei *r, const state *s, const search *w)
{
    const undo *u;
    const pin *p;
    int i;
    U32 k;
    for (u = s->undo; u; u = u->next)
        if (leads_there(r, w, u->was))
            return TRUE;
    for (p = r->pins; p; p = p->up)
        for (i = 0; i < p->n; i++) {
            const item *it;
            for (it = p->is[i].first; it; it = it->next) {
                if (leads_there(r, w, it->e.cells)
                    || leads_there(r, w, it->e.v.set))
                    return TRUE;
                if (it->pairs) {
                    if (leads_there(r, w, it->pairs->rest))
                        return TRUE;
                    for (k = 0; k < it->pairs->n; k++)
                        if (leads_there(r, w, it->pairs->at[k].cells))
                            return TRUE;
                    if (it->settled)
                        for (k = 0; k <= it->pairs->n; k++)
                            if (leads_there(r, w, it->settled[k].set))
                                return TRUE;
                }
                if (it->list)
                    for (k = 0; k < it->list->n + 2; k++) {
                        const entry *e =
                            k < it->list->n ? &it->list->at[k]
                                            : &it->list->rest[k - it->list->n];
                        if (leads_there(r, w, e->cells)
                            || leads_there(r, w, e->v.set))
                            return TRUE;
                    }
            }
        }
    return FALSE;
}

#define MOST_ROUNDS 16

static bool
is_led_to(pTHX_ rhei *r, const state *s, atom a)
{
    search w;
    int round;
    const undo *u;
    const pin *p;
    int i;
    U32 k;
    new_walk(r);
    r->seen[a] = r->epoch;
    w.mask = BIT_OF(a);
    for (round = 0; round < MOST_ROUNDS; round++) {
        w.next = 0;
        w.some = FALSE;
        if (is_held(r, s, &w) || search_map(r, s, &w, s->map))
            return TRUE;
        if (!w.some)
            return FALSE;
        w.mask = w.next;
    }
    new_walk(r);
    walk_names(aTHX_ r, s, s->map);
    for (u = s->undo; u; u = u->next)
        walk_set(aTHX_ r, s, u->was);
    for (p = r->pins; p; p = p->up)
        for (i = 0; i < p->n; i++) {
            const item *it;
            for (it = p->is[i].first; it; it = it->next) {
                walk_set(aTHX_ r, s, it->e.cells);
                walk_set(aTHX_ r, s, it->e.v.set);
                if (it->pairs) {
                    walk_set(aTHX_ r, s, it->pairs->rest);
                    for (k = 0; k < it->pairs->n; k++)
                        walk_set(aTHX_ r, s, it->pairs->at[k].cells);
                    if (it->settled)
                        for (k = 0; k <= it->pairs->n; k++)
                            walk_set(aTHX_ r, s, it->settled[k].set);
                }
                if (it->list)
                    for (k = 0; k < it->list->n + 2; k++) {
                        const entry *e =
                            k < it->list->n ? &it->list->at[k]
                                            : &it->list->rest[k - it->list->n];
                        walk_set(aTHX_ r, s, e->cells);
                        walk_set(aTHX_ r, s, e->v.set);
                    }
            }
        }
    return r->seen[a] == r->epoch;
}

/* Does anything lead to it? */
static bool
in_use(pTHX_ rhei *r, const state *s, atom a)
{
    teller *const telling = r->telling;
    bool is;
    r->telling = NULL;
    is = is_led_to(aTHX_ r, s, a);
    r->telling = telling;
    if (telling) /* it depends on the whole state. See make */
        telling->fails = TRUE;
    return is;
}

/* While a summary is made: a name that is in the state on each way where a got
 * older. A meet with another way says ABSENT of it. */
static atom
mark_of(pTHX_ rhei *r, atom a)
{
    return atom_by(aTHX_ r, BY_PART, NAME, a, THE_REST);
}

static void
age_told(pTHX_ rhei *r, state *s, atom a, bool is_first)
{
    const atom name = mark_of(aTHX_ r, a);
    const leaf *mark = find(s->map, name);
    if (is_first) {
        leaf *new = leaf_for(aTHX_ r, NULL, name, 0);
        new->v.set = just(aTHX_ r, a);
        mark = new;
    }
    s->map = without_leaf(aTHX_ r, s->map, name);
    age(aTHX_ r, s, a);
    if (mark)
        s->map = with_leaf(aTHX_ r, s->map, mark);
}

/* A new thing, with nothing in it. */
static atom
make(pTHX_ rhei *r, state *s, atom a)
{
    leaf *l;
    if (r->is_late)
        r->atoms[a].made_late = TRUE;
    if (s->dead)
        return a;
    if (r->atoms[a].many) { /* one more of them */
        leaf *new = new_leaf(aTHX_ r, NULL, a);
        const leaf *old = leaf_at(r, s, a);
        new->v = of_type(r->atoms[a].kind == CELL ? UNDEF : NONE);
        new->shape = r->atoms[a].kind >= ARRAY && r->atoms[a].kind <= FIELDS
                         ? new_shape(aTHX_ r, 0)
                         : NULL;
        put(aTHX_ r, s, old ? meet_leaves(aTHX_ r, old, new) : new);
        return a;
    }
    {
        teller *const telling = r->telling;
        r->telling = NULL;
        const bool is_used = (r->atoms[a].taken || r->pins)
                             && find(s->map, a) && in_use(aTHX_ r, s, a);
        const bool is_first =
            telling && !was_told(telling, a, WAS_IN_USE | WAS_IDLE | WAS_GONE);
        if (is_first) {
            state in = *s;
            in.map = telling->in;
            const bool is_there = find(s->map, a) != NULL;
            /* (a summary looks at the state that came in) */
            if (is_there
                && (!find(in.map, a) || in_use(aTHX_ r, &in, a) != is_used))
                telling->fails = TRUE;
            r->telling = telling;
            tell(r, a,
                 is_used    ? WAS_IN_USE
                 : is_there ? WAS_IDLE
                            : WAS_GONE);
        }
        r->telling = telling;
        if (is_used && telling && was_told(telling, a, WAS_IN_USE))
            age_told(aTHX_ r, s, a, is_first);
        else if (is_used)
            age(aTHX_ r, s, a);
    }
    l = new_leaf(aTHX_ r, NULL, a);
    l->v = of_type(r->atoms[a].kind == CELL ? UNDEF : NONE);
    if (r->atoms[a].kind >= ARRAY && r->atoms[a].kind <= FIELDS)
        l->shape = new_shape(aTHX_ r, 0);
    put(aTHX_ r, s, l);
    return a;
}

/* The place in the program, and which of the things that it makes. */
static atom
at_op(pTHX_ rhei *r, const op_t *o, int kind, U32 which)
{
    return atom_by(aTHX_ r, BY_OP, kind, PTR2UV(o), which);
}

/* -- the states of two ways */

/* Does a come before b, of the same `local`? */
static bool
is_later(const undo *a, const undo *b)
{
    return a->holder != b->holder ? a->holder > b->holder : a->part > b->part;
}

/* What is undone later, on either way. A name that only one of them opened is
 * cleared, if it was. */
static undo *
meet_undo(pTHX_ rhei *r, undo *a, undo *b)
{
    undo *u, *from = a;
    set_t was;
    bool maybe, is_one, more;
    if (a == b)
        return a;
    is_one = a && b && a->depth == b->depth && a->by && a->by == b->by;
    if (a && b && a->depth == b->depth && a->name == b->name && a->by == b->by
        && a->block == b->block && a->part == b->part
        && a->holder == b->holder) {
        undo *next = meet_undo(aTHX_ r, a->next, b->next);
        was = a->was == b->was
                  ? a->was
                  : both(aTHX_ r, a->was ? a->was : just(aTHX_ r, ABSENT),
                         b->was ? b->was : just(aTHX_ r, ABSENT));
        maybe = a->maybe || b->maybe;
        more = a->more || b->more;
        if (next == a->next && was == a->was && maybe == a->maybe
            && more == a->more)
            return a;
        u = TAKE(&r->scratch, 1, undo);
        *u = *a;
        u->next = next;
        u->more = more;
        u->depth = (next ? next->depth : 0) + !more;
        u->was = was;
        u->maybe = maybe;
        r->grew = TRUE;
        return u;
    }
    if (!a || (b && b->depth > a->depth) || (is_one && is_later(b, a)))
        from = b;
    if (from->block) {
        give_up(aTHX_ r, "a defer that only one way comes to");
        return a;
    }
    more = is_one || from->more;
    u = TAKE(&r->scratch, 1, undo);
    *u = *from;
    u->next = from == a ? meet_undo(aTHX_ r, a->next, b)
                        : meet_undo(aTHX_ r, a, b->next);
    u->more = more;
    u->depth = (u->next ? u->next->depth : 0) + !more;
    u->maybe = TRUE;
    if (from == b || !from->maybe || u->next != from->next
        || more != from->more)
        r->grew = TRUE;
    else
        return a;
    return u;
}

/* Some holders have another number now, so the parts of each `local` are put
 * in order again. The entries are nobody else's yet. */
static void
undo_in_order(pTHX_ rhei *r, undo *u)
{
    for (; u; u = u->next)
        while (u->more) { /* the last of the rest comes here */
            undo *v = u, *last = u, *before = NULL;
            while (v->more) {
                if (is_later(v->next, last))
                    last = v->next;
                v = v->next;
            }
            if (last != u) {
                const undo is = *u;
                u->holder = last->holder, u->part = last->part;
                u->was = last->was, u->maybe = last->maybe;
                last->holder = is.holder, last->part = is.part;
                last->was = is.was, last->maybe = is.maybe;
            }
            for (v = u; v->more && !before; v = v->next)
                if (v->next->holder == u->holder && v->next->part == u->part)
                    before = v;
            if (!before)
                break;
            v = before->next;
            u->was = both(aTHX_ r, u->was ? u->was : just(aTHX_ r, ABSENT),
                          v->was ? v->was : just(aTHX_ r, ABSENT));
            u->maybe = TRUE;
            before->more = v->more;
            before->next = v->next;
        }
}

static const fact *
meet_facts(pTHX_ rhei *r, const fact *a, const fact *b)
{
    const fact *f, *g;
    fact *all = NULL;
    bool same = TRUE;
    if (a == b)
        return a;
    for (f = a; f; f = f->next) {
        for (g = b; g && g->path != f->path; g = g->next)
            NOOP;
        if (g && g->cells == f->cells) {
            fact *new = TAKE(&r->scratch, 1, fact);
            *new = *f;
            new->v = join(aTHX_ r, f->v, g->v);
            new->needs = both(aTHX_ r, f->needs, g->needs);
            if (new->v.type != f->v.type || new->v.set != f->v.set
                || new->needs != f->needs)
                same = FALSE;
            new->next = all;
            all = new;
        }
        else
            same = FALSE;
    }
    if (same)
        return a;
    r->grew = TRUE;
    return all;
}

static state *
copy_state(pTHX_ rhei *r, const state *s)
{
    state *to = TAKE(&r->scratch, 1, state);
    *to = *s;
    return to;
}

/* *a becomes the state where the way of *a and that of b meet. True if that
 * adds to it. */
static bool
meet(pTHX_ rhei *r, state **a, const state *b)
{
    if (!b || b->dead)
        return FALSE;
    if (!*a || (*a)->dead) {
        if (*a)
            **a = *b;
        else
            *a = copy_state(aTHX_ r, b);
        return TRUE;
    }
    r->grew = FALSE;
    (*a)->undo = meet_undo(aTHX_ r, (*a)->undo, b->undo);
    (*a)->map = meet_maps(aTHX_ r, (*a)->map, b->map);
    (*a)->facts = meet_facts(aTHX_ r, (*a)->facts, b->facts);
    return r->grew;
}

/* The same at the top of a loop, where the number of positions must come to an
 * end. */
static bool
meet_again(pTHX_ rhei *r, state **a, const state *b)
{
    bool grew;
    r->widen = TRUE;
    grew = meet(aTHX_ r, a, b);
    r->widen = FALSE;
    return grew;
}

static state *
dead_state(pTHX_ rhei *r)
{
    state *s = TAKE(&r->scratch, 1, state);
    s->dead = TRUE;
    return s;
}

static undo *
open_undo(pTHX_ rhei *r, state *s)
{
    undo *u = TAKE(&r->scratch, 1, undo);
    u->next = s->undo;
    u->depth = DEPTH(s) + 1;
    s->undo = u;
    return u;
}

/* The name leads to what it leads to now, on each way out of this scope. */
static void
keep_name(pTHX_ rhei *r, state *s, atom name)
{
    undo *u = open_undo(aTHX_ r, s);
    u->name = name;
    u->was = name_now(r, s, name);
}

static void
put_part(pTHX_ rhei *r, state *s, atom holder, atom part, set_t cells);
static void may_fill(pTHX_ rhei *r, state *s, atom array, atom part);

static value_t contents(pTHX_ rhei *r, const state *s, set_t cells);
static void lose_any(pTHX_ rhei *r, state *s, atom h);
static void
push_value(pTHX_ rhei *r, state *s, atom array, value_t v, bool surely);
static type_t of_list(pTHX_ rhei *r, const state *s, const list_t *l);

/* Undoes what was opened since there were `depth` of them, the newest first.
 */
static void
unwind(pTHX_ rhei *r, state *s, int depth)
{
    while (!s->dead && DEPTH(s) > depth) {
        undo *u = s->undo;
        s->undo = u->next;
        if (!r->edits)
            edit_map(aTHX_ r);
        if (u->block) {
            r->edits = NULL;
            frame f;
            Zero(&f, 1, frame);
            f.kind = DEFER;
            f.up = r->frame;
            f.depth = DEPTH(s);
            r->frame = &f;
            {
                const set_t matched = name_now(r, s, MATCHED);
                op(aTHX_ r, s, u->block);
                if (u->block->has_match && !s->dead)
                    put_name(aTHX_ r, s, MATCHED, matched);
            }
            r->frame = f.up;
        }
        else if (u->name) {
            s->undo = u;
            put_name(aTHX_ r, s, u->name,
                     u->maybe ? both(aTHX_ r, name_now(r, s, u->name),
                                     u->was ? u->was : just(aTHX_ r, ABSENT))
                              : u->was);
            s->undo = u->next;
        }
        else if (u->maybe) { /* it is what it was, or was not there, or has
                                nothing to do with this */
            const shape *now = parts(r, s, u->holder);
            U32 i;
            if (u->part != THE_REST)
                put_part(aTHX_ r, s, u->holder, u->part,
                         both(aTHX_ r,
                              cells_of_part(aTHX_ r, s, u->holder, u->part),
                              u->was));
            else {
                if (u->was)
                    for (i = 0; i < now->n; i++)
                        put_part(aTHX_ r, s, u->holder, now->at[i].part,
                                 both(aTHX_ r, now->at[i].cells, u->was));
                put_part(aTHX_ r, s, u->holder, THE_REST, u->was);
            }
            lose_any(aTHX_ r, s, u->holder);
        }
        else {
            if (r->atoms[u->holder].kind == ARRAY
                && has_atom(r, u->was, ABSENT))
                may_fill(aTHX_ r, s, u->holder, u->part);
            /* the gaps before it go with it */
            if (r->atoms[u->holder].kind == ARRAY
                && has_atom(r, u->was, ABSENT)) {
                atom i;
                for (i = u->part; i-- > 0;) {
                    const set_t cells =
                        cells_of_part(aTHX_ r, s, u->holder, i);
                    if (!(contents(aTHX_ r, s, cells).type & UNDEFS))
                        break;
                    put_part(aTHX_ r, s, u->holder, i,
                             maybe_not(aTHX_ r, cells));
                }
            }
            put_part(aTHX_ r, s, u->holder, u->part, u->was);
        }
    }
    r->edits = NULL;
}

/* The state s goes to one of the ways out of the frame f. What is open inside
 * f is undone on the way. */
static void
leave_to(pTHX_ rhei *r, frame *f, state **way, const state *s)
{
    state copy;
    if (s->dead)
        return;
    if (r->telling) {
        const frame *in = r->frame;
        while (in && in != f && in != r->telling->frame)
            in = in->up;
        if (in != f)
            r->telling->fails = TRUE;
    }
    if (DEPTH(s) > f->depth) {
        frame *was = r->frame;
        copy = *s;
        if (r->leaving == DEEPEST) {
            too_much(aTHX_ r, "it takes too much memory to read");
            return;
        }
        r->leaving++;
        r->frame = f;
        unwind(aTHX_ r, &copy, f->depth);
        r->frame = was;
        r->leaving--;
        s = &copy;
    }
    meet(aTHX_ r, way, s);
}

/* Here perl may die. Where nothing catches that, only the defer blocks matter.
 */
static void
may_die(pTHX_ rhei *r, const state *s)
{
    frame *f = r->frame;
    if (s->dead || !f || (!r->catching && !r->defers))
        return;
    while (f->kind != EVAL && f->kind != SUB && f->up)
        f = f->up;
    if (f->died_with == s->map && f->died_at == s->undo && f->dies)
        return;
    f->died_with = s->map;
    f->died_at = s->undo;
    leave_to(aTHX_ r, f, &f->dies, s);
}

/* ---- what an op gives */

static item *
add_item(pTHX_ rhei *r, items *to)
{
    item *i = TAKE(&r->scratch, 1, item);
    i->born = r->now;
    if (to->last)
        to->last->next = i;
    else
        to->first = i;
    to->last = i;
    return i;
}

static items
one_value(pTHX_ rhei *r, value_t v)
{
    items is = NOTHING;
    add_item(aTHX_ r, &is)->e.v = v;
    return is;
}

static items
value(pTHX_ rhei *r, type_t t)
{
    return one_value(aTHX_ r, of_type(t));
}

static items
cells_at(pTHX_ rhei *r, set_t cells, atom path, set_t needs)
{
    items is = NOTHING;
    item *i = add_item(aTHX_ r, &is);
    i->e.cells = cells;
    i->path = path;
    i->needs = both(aTHX_ r, needs, cells);
    i->via = needs;
    return is;
}

static void
append(items *to, items more)
{
    if (!more.first)
        return;
    if (to->last)
        to->last->next = more.first;
    else
        to->first = more.first;
    to->last = more.last;
}

static value_t
contents(pTHX_ rhei *r, const state *s, set_t cells)
{
    value_t v = NOTHING_YET;
    U32 i;
    atom c;
    EACH (r, cells, i, c)
        v = join(aTHX_ r, v, content(aTHX_ r, s, c));
    if (r->sets[cells].n > 1 && has_atom(r, cells, WORLD))
        v = from_outside(aTHX_ r, v);
    return v;
}

static value_t
read_entry(pTHX_ rhei *r, const state *s, const entry *e)
{
    value_t v;
    if (e->fixed || !e->cells)
        return e->v;
    v = contents(aTHX_ r, s, e->cells);
    return e->mixed ? join(aTHX_ r, v, e->v) : v;
}

static const fact *
fact_of(pTHX_ rhei *r, const state *s, const item *i)
{
    const fact *f;
    if (!i->path || i->e.fixed || is_old(r, i))
        return NULL;
    for (f = s->facts; f;
         f = f->next) /* (its holder may not know that the part is there, and a
                         key may be known better) */
        if (f->path == i->path
            && (f->cells == i->e.cells
                || both(aTHX_ r, f->cells,
                        without(aTHX_ r, i->e.cells, ABSENT))
                       == f->cells))
            return f;
    return NULL;
}

static entry
join_entries(pTHX_ rhei *r, const entry *a, const entry *b)
{
    entry e;
    const bool a_none = !a->cells && !a->v.type,
               b_none = !b->cells && !b->v.type;
    if (a_none)
        return *b;
    if (b_none)
        return *a;
    e.v = join(aTHX_ r, a->v, b->v);
    e.cells = both(aTHX_ r, a->cells, b->cells);
    e.fixed = (a->fixed || !a->cells) && (b->fixed || !b->cells);
    e.mixed =
        a->mixed || b->mixed || !a->cells || !b->cells || a->fixed != b->fixed;
    return e;
}

/* The same entry, read now. What is written later to its cells is still seen.
 */
static entry
fix(pTHX_ rhei *r, const state *s, const entry *e)
{
    entry to = *e;
    if (e->fixed || !e->cells)
        return to;
    to.v = read_entry(aTHX_ r, s, e);
    to.fixed = TRUE;
    return to;
}

/* -- lists */

static list_t *
new_list(pTHX_ rhei *r)
{
    list_t *l = TAKE(&r->scratch, 1, list_t);
    l->parity = 1;
    return l;
}

#define ALLOWS(parity, i) ((parity) & (1 << ((i) & 1)))
#define SHIFTED(parity, i) \
    ((i) & 1 ? (U8)((((parity) & 1) << 1) | ((parity) >> 1)) : (parity))

/* e may be at any position from `from` on whose parity is allowed. */
static void
place(pTHX_ rhei *r, list_t *l, const entry *e, U32 from, U8 parity)
{
    U32 i;
    for (i = from; i < l->n; i++)
        if (ALLOWS(parity, i))
            l->at[i] = join_entries(aTHX_ r, &l->at[i], e);
    for (i = l->n; i < l->n + 2; i++)
        if (ALLOWS(parity, i))
            l->rest[i - l->n] = join_entries(aTHX_ r, &l->rest[i - l->n], e);
    l->more = TRUE;
}

static void
list_push(pTHX_ rhei *r, list_t *l, entry e)
{
    const U8 flipped = SHIFTED(l->parity, 1);
    if (l->n == l->always && !l->more && l->n < MOST_LIST) {
        l->at[l->n++] = e;
        l->always++;
    }
    else {
        place(aTHX_ r, l, &e, l->always, l->parity);
        if (l->always < l->n)
            l->always++;
    }
    l->parity = flipped;
}

static entry
list_at(pTHX_ rhei *r, const list_t *l, U32 i)
{
    entry e = i < l->n  ? l->at[i]
              : l->more ? l->rest[(i - l->n) & 1]
                        : NO_ENTRY,
          none = NO_ENTRY;
    if (i < l->always)
        return e;
    none.v = of_type(UNDEF);
    if (e.cells && !e.fixed) {
        e.cells = maybe_not(aTHX_ r, e.cells);
        return e;
    }
    return join_entries(aTHX_ r, &e, &none);
}

/* All that is in it: one entry for any of them. */
static entry
list_any(pTHX_ rhei *r, const list_t *l)
{
    entry e = NO_ENTRY;
    U32 i;
    for (i = 0; i < l->n; i++)
        e = join_entries(aTHX_ r, &e, &l->at[i]);
    if (l->more)
        for (i = 0; i < 2; i++)
            e = join_entries(aTHX_ r, &e, &l->rest[i]);
    return e;
}

static void
list_append(pTHX_ rhei *r, list_t *to, const list_t *l)
{
    U32 i;
    U8 parity = 0;
    if (to->n == to->always && !to->more && to->n + l->n <= MOST_LIST) {
        for (i = 0; i < l->n; i++)
            to->at[to->n + i] = l->at[i];
        to->rest[0] = l->rest[0];
        to->rest[1] = l->rest[1];
        to->more = l->more;
        to->always = to->n + l->always;
        to->parity = SHIFTED(l->parity, to->n);
        to->n += l->n;
        return;
    }
    for (i = 0; i < l->n + (l->more ? 2 : 0); i++)
        place(aTHX_ r, to, i < l->n ? &l->at[i] : &l->rest[i - l->n],
              to->always, SHIFTED(to->parity, i));
    for (i = 0; i < 2; i++)
        if (ALLOWS(l->parity, i))
            parity |= SHIFTED(to->parity, i);
    to->parity = parity;
    to->always =
        to->always + l->always < to->n ? to->always + l->always : to->n;
}

static list_t *
list_join(pTHX_ rhei *r, const list_t *a, const list_t *b)
{
    list_t *l = new_list(aTHX_ r);
    U32 i;
    l->n = a->n > b->n ? a->n : b->n;
    l->always = a->always < b->always ? a->always : b->always;
    l->more = a->more || b->more;
    l->parity = a->parity | b->parity;
    for (i = 0; i < l->n + 2; i++) {
        const entry *mine = i < a->n  ? &a->at[i]
                            : a->more ? &a->rest[(i - a->n) & 1]
                                      : &NO_ENTRY;
        const entry *its = i < b->n  ? &b->at[i]
                           : b->more ? &b->rest[(i - b->n) & 1]
                                     : &NO_ENTRY;
        const entry e = join_entries(aTHX_ r, mine, its);
        if (i < l->n)
            l->at[i] = e;
        else
            l->rest[i - l->n] = e;
    }
    return l;
}

static bool
same_entry(const entry *a, const entry *b)
{
    return a->v.type == b->v.type && a->v.set == b->v.set
           && a->cells == b->cells;
}

static bool
same_list(const list_t *a, const list_t *b)
{
    U32 i;
    if (a->n != b->n || a->always != b->always || a->more != b->more
        || a->parity != b->parity)
        return FALSE;
    for (i = 0; i < a->n; i++)
        if (!same_entry(&a->at[i], &b->at[i]))
            return FALSE;
    return same_entry(&a->rest[0], &b->rest[0])
           && same_entry(&a->rest[1], &b->rest[1]);
}

static entry
entry_of(value_t v)
{
    entry e = NO_ENTRY;
    e.v = v;
    return e;
}

static entry
entry_at(set_t cells)
{
    entry e = NO_ENTRY;
    e.cells = cells;
    return e;
}

/* An unknown key of a hash is a string. */
static value_t
key_value(pTHX_ rhei *r, atom key)
{
    value_t v;
    if (key == THE_REST)
        return of_type(STR);
    v = of_text(aTHX_ r, r->atoms[key].text);
    return v;
}

static list_t *
pairs_list(pTHX_ rhei *r, const shape *h)
{
    list_t *l = new_list(aTHX_ r);
    U32 i;
    l->more = h->n || h->rest;
    for (i = 0; i <= h->n; i++) {
        entry k, v;
        if (i == h->n && !h->rest)
            break;
        k = entry_of(key_value(aTHX_ r, i < h->n ? h->at[i].part : THE_REST));
        v = entry_at(
            without(aTHX_ r, i < h->n ? h->at[i].cells : h->rest, ABSENT));
        l->rest[0] = join_entries(aTHX_ r, &l->rest[0], &k);
        l->rest[1] = join_entries(aTHX_ r, &l->rest[1], &v);
        if (i < h->n && !has_atom(r, h->at[i].cells, ABSENT) && l->always < 2)
            l->always = 2;
    }
    /* so that the first two are positions */
    if (l->always) {
        l->n = 2;
        l->at[0] = l->rest[0];
        l->at[1] = l->rest[1];
    }
    return l;
}

static list_t *
list_of(pTHX_ rhei *r, items is)
{
    list_t *l = new_list(aTHX_ r);
    const item *i;
    for (i = is.first; i; i = i->next)
        if (i->kind == ONE)
            list_push(aTHX_ r, l, i->e);
        else
            list_append(aTHX_ r, l,
                        i->kind == LIST ? i->list
                                        : pairs_list(aTHX_ r, i->pairs));
    return l;
}

/* The same, as it is read now. */
static list_t *
read_list(pTHX_ rhei *r, const state *s, items is)
{
    list_t *l;
    U32 k;
    item *i;
    items read = NOTHING;
    for (i = is.first; i; i = i->next) {
        const fact *f = i->kind == ONE ? fact_of(aTHX_ r, s, i) : NULL;
        const item *next;
        item *to = add_item(aTHX_ r, &read);
        next = to->next;
        *to = *i;
        to->next = (item *)next;
        if (f)
            to->e = entry_of(f->v);
    }
    l = list_of(aTHX_ r, read);
    for (k = 0; k < l->n + 2; k++) {
        entry *e = k < l->n ? &l->at[k] : &l->rest[k - l->n];
        if (e->cells || e->v.type)
            *e = entry_of(read_entry(aTHX_ r, s, e));
    }
    return l;
}

static items
a_list(pTHX_ rhei *r, list_t *l)
{
    items is = NOTHING;
    item *i = add_item(aTHX_ r, &is);
    i->kind = LIST;
    i->list = l;
    return is;
}

/* Any number of what e has. */
static items
any_number(pTHX_ rhei *r, entry e)
{
    list_t *l = new_list(aTHX_ r);
    l->more = TRUE;
    l->parity = 3;
    l->rest[0] = l->rest[1] = e;
    return a_list(aTHX_ r, l);
}

/* The value where one is wanted: that of the last. */
static value_t
scalar_of(pTHX_ rhei *r, const state *s, items is)
{
    const item *i = is.last;
    const fact *f;
    entry e;
    if (!i)
        return of_type(UNDEF);
    if (i->kind == ONE)
        return (f = fact_of(aTHX_ r, s, i)) ? f->v
                                            : read_entry(aTHX_ r, s, &i->e);
    if (i->kind == PAIRS)
        return of_type(ANY);
    e = list_any(aTHX_ r, i->list);
    return i->list->always
               ? read_entry(aTHX_ r, s, &e)
               : with_type(aTHX_ r, read_entry(aTHX_ r, s, &e), UNDEF);
}

/* Nobody says what it gives. */
static items
anything(pTHX_ rhei *r)
{
    return any_number(aTHX_ r, entry_of(of_type(ANY)));
}

/* What several ways gave, once they have met. ways[i] is the state in which
 * gave[i] was given. */
static items
one_of(pTHX_ rhei *r, state *const *ways, const items *gave, int n)
{
    items is = NOTHING;
    list_t *all = NULL;
    bool ones = TRUE;
    int w, first = -1;
    for (w = 0; w < n; w++) {
        if (ways[w]->dead)
            continue;
        if (first < 0)
            first = w;
        if (!gave[w].first || gave[w].first->next
            || gave[w].first->kind != ONE)
            ones = FALSE;
    }
    if (first < 0)
        return NOTHING;
    if (ones) {
        item *to = add_item(aTHX_ r, &is);
        for (w = 0; w < n; w++) {
            entry e;
            const fact *f;
            if (ways[w]->dead)
                continue;
            e = fix(aTHX_ r, ways[w], &gave[w].first->e);
            if ((f = fact_of(aTHX_ r, ways[w], gave[w].first)))
                e.v = f->v;
            to->e = join_entries(aTHX_ r, &to->e, &e);
        }
        return is;
    }
    for (w = 0; w < n; w++) {
        list_t *l;
        U32 i;
        if (ways[w]->dead)
            continue;
        l = list_of(aTHX_ r, gave[w]);
        for (i = 0; i < l->n + 2; i++) {
            entry *e = i < l->n ? &l->at[i] : &l->rest[i - l->n];
            *e = fix(aTHX_ r, ways[w], e);
        }
        all = all ? list_join(aTHX_ r, all, l) : l;
    }
    if (!all->n && !all->more)
        return NOTHING;
    return a_list(aTHX_ r, all);
}

/* ---- containers */

/* The cells of one position or key. */
static set_t
cells_of_part(pTHX_ rhei *r, const state *s, atom holder, atom part)
{
    const shape *h = parts(r, s, holder);
    U32 low = 0, high = h->n;
    if (holder == WORLD)
        return just(aTHX_ r, WORLD);
    if (r->atoms[holder].kind == ARRAY) {
        if (part < h->n)
            return h->at[part].cells;
    }
    else {
        while (low < high) {
            const U32 mid = (low + high) / 2;
            if (h->at[mid].part < part)
                low = mid + 1;
            else
                high = mid;
        }
        if (low < h->n && h->at[low].part == part)
            return h->at[low].cells;
    }
    return maybe_not(aTHX_ r, h->rest);
}

/* All its cells, without what is not there. */
static set_t
cells_in(pTHX_ rhei *r, const state *s, atom holder)
{
    const shape *h = parts(r, s, holder);
    set_t cells;
    pile all;
    U32 i;
    if (holder == WORLD)
        return just(aTHX_ r, WORLD);
    if (!h->n)
        return h->rest;
    pile_start(&all);
    pile_on(aTHX_ &all, r->sets[h->rest].at, r->sets[h->rest].n);
    for (i = 0; i < h->n; i++) {
        cells = h->at[i].cells;
        pile_on(aTHX_ &all, r->sets[cells].at, r->sets[cells].n);
    }
    for (i = 0; i < all.n; i++)
        if (all.at[i] == ABSENT)
            all.at[i--] = all.at[--all.n];
    return pile_done(aTHX_ r, &all);
}

/* The part gets these cells: {ABSENT} is a part that is not there. */
static void
put_part(pTHX_ rhei *r, state *s, atom holder, atom part, set_t cells)
{
    const shape *h = parts(r, s, holder);
    shape *to;
    U32 i, n = h->n, at;
    if (holder == WORLD)
        return;
    if (part == THE_REST) {
        to = new_shape(aTHX_ r, n);
        Copy(h->at, to->at, n, part_t);
        to->rest = both(aTHX_ r, h->rest, without(aTHX_ r, cells, ABSENT));
        put_shape(aTHX_ r, s, holder, to);
        return;
    }
    if (r->atoms[holder].kind == ARRAY) {
        if (part >= MOST_AT) {
            put_part(aTHX_ r, s, holder, THE_REST, cells);
            return;
        }
        to = new_shape(aTHX_ r, part < n ? n : part + 1);
        for (i = 0; i < to->n; i++) {
            to->at[i].part = i;
            to->at[i].cells =
                i < n ? h->at[i].cells : maybe_not(aTHX_ r, h->rest);
        }
        to->at[part].cells = cells;
        to->rest = h->rest;
        while (to->n && to->at[to->n - 1].cells == just(aTHX_ r, ABSENT)
               && !to->rest)
            to->n--;
        put_shape(aTHX_ r, s, holder, to);
        return;
    }
    for (at = 0; at < n && h->at[at].part < part; at++)
        NOOP;
    if (at < n && h->at[at].part == part) {
        const bool gone = cells == just(aTHX_ r, ABSENT) && !h->rest;
        to = new_shape(aTHX_ r, n);
        Copy(h->at, to->at, n, part_t);
        if (gone) {
            Move(to->at + at + 1, to->at + at, n - at - 1, part_t);
            to->n--;
        }
        else
            to->at[at].cells = cells;
    }
    else {
        if (cells == just(aTHX_ r, ABSENT) && !h->rest)
            return;
        if (n >= MOST_KEYS) {
            put_part(aTHX_ r, s, holder, THE_REST, cells);
            return;
        }
        to = new_shape(aTHX_ r, n + 1);
        Copy(h->at, to->at, at, part_t);
        to->at[at].part = part;
        to->at[at].cells = cells;
        Copy(h->at + at, to->at + at + 1, n - at, part_t);
    }
    to->rest = h->rest;
    put_shape(aTHX_ r, s, holder, to);
}

/* How many an array has at least, and whether it has just as many. */
static U32
least_of(const rhei *r, const state *s, atom array, bool *exact)
{
    const shape *h = parts(r, s, array);
    U32 n = 0;
    if (array == WORLD) {
        *exact = FALSE;
        return 0;
    }
    while (n < h->n && !has_atom(r, h->at[n].cells, ABSENT))
        n++;
    *exact = n == h->n && !h->rest && !r->atoms[array].many;
    return n;
}

/* A cell for one more part of an array. Its own number may be in use for
 * another position, after a shift. */
static atom
new_cell(pTHX_ rhei *r, state *s, atom array, U32 position)
{
    const set_t now = cells_in(aTHX_ r, s, array);
    U32 i;
    for (i = 0; i < 2 * MOST_AT; i++) {
        const atom cell = atom_by(aTHX_ r, BY_PART, CELL, array,
                                  (position + i) % (2 * MOST_AT));
        if (r->atoms[cell].many || !has_atom(r, now, cell))
            return make(aTHX_ r, s, cell);
    }
    return make(aTHX_ r, s, atom_by(aTHX_ r, BY_PART, CELL, array, THE_REST));
}

/* The part is there from now on, and these are its cells: a write to it is
 * about to come, or a reference to it. */
static set_t
vivify_part(pTHX_ rhei *r, state *s, atom holder, atom part, bool surely)
{
    const bool is_array = r->atoms[holder].kind == ARRAY;
    set_t now;
    atom cell;
    if (holder == WORLD)
        return just(aTHX_ r, WORLD);
    if (is_array && part != THE_REST && part >= MOST_AT)
        part = THE_REST;
    if (part == THE_REST) {
        cell = atom_by(aTHX_ r, BY_PART, CELL, holder, THE_REST);
        /* (there may be a gap before it) */
        if (is_array || !has_atom(r, parts(r, s, holder)->rest, cell))
            make(aTHX_ r, s, cell);
        /* and each that may not be there may be a gap from now on */
        if (is_array) {
            const shape *h = parts(r, s, holder);
            shape *to = new_shape(aTHX_ r, h->n);
            U32 i;
            for (i = 0; i < h->n; i++) {
                to->at[i] = h->at[i];
                if (has_atom(r, h->at[i].cells, ABSENT))
                    to->at[i].cells =
                        both(aTHX_ r, h->at[i].cells, just(aTHX_ r, cell));
            }
            to->rest = both(aTHX_ r, h->rest, just(aTHX_ r, cell));
            put_shape(aTHX_ r, s, holder, to);
        }
        else
            put_part(aTHX_ r, s, holder, THE_REST, just(aTHX_ r, cell));
        return cells_in(aTHX_ r, s, holder);
    }
    now = cells_of_part(aTHX_ r, s, holder, part);
    if (!has_atom(r, now, ABSENT))
        return now;
    if (is_array) { /* the positions before it are there too */
        bool exact;
        U32 i = least_of(r, s, holder, &exact);
        for (; i < part && !s->dead; i++)
            vivify_part(aTHX_ r, s, holder, i, surely);
        now = cells_of_part(aTHX_ r, s, holder, part);
    }
    cell = atom_by(aTHX_ r, BY_PART, CELL, holder, part);
    if (r->atoms[cell].many)
        make(aTHX_ r, s, cell);
    else if (!has_atom(r, now, cell))
        cell = is_array ? new_cell(aTHX_ r, s, holder, part)
                        : make(aTHX_ r, s, cell);
    else
        put_value(aTHX_ r, s, cell,
                  with_type(aTHX_ r, content(aTHX_ r, s, cell), UNDEF));
    now = both(aTHX_ r, cells_of_part(aTHX_ r, s, holder, part),
               just(aTHX_ r, cell));
    if (surely && !r->atoms[holder].many)
        now = without(aTHX_ r, now, ABSENT);
    put_part(aTHX_ r, s, holder, part, now);
    return without(aTHX_ r, now, ABSENT);
}

/* An array loses its last element, and those before it that were never there.
 * But a call that was given the array has made them, and that is not seen. */
static void
may_fill(pTHX_ rhei *r, state *s, atom array, atom part)
{
    atom i;
    if (array == WORLD || part > parts(r, s, array)->n)
        return;
    for (i = 0; i < part; i++)
        if (cells_of_part(aTHX_ r, s, array, i) == just(aTHX_ r, ABSENT))
            vivify_part(aTHX_ r, s, array, i, FALSE);
}

/* A write. To one cell it replaces what is there. To one of several, it adds
 * to each. */
/* These cells, with the elements that they stand for. Those are made now, as
 * by a write to an argument. */
static set_t
made_now(pTHX_ rhei *r, state *s, set_t cells)
{
    set_t was;
    U32 i;
    atom a;
    do {
        was = cells;
        EACH (r, was, i, a)
            if (r->atoms[a].how == BY_WRITE && leaf_at(r, s, a))
                cells = both(aTHX_ r, cells,
                             ((const leaf *)leaf_at(r, s, a))->bound);
        EACH (r, was, i, a)
            if (r->atoms[a].how == BY_WRITE)
                cells =
                    both(aTHX_ r, cells,
                         without(aTHX_ r,
                                 vivify_part(aTHX_ r, s, (atom)r->atoms[a].a,
                                             r->atoms[a].b, FALSE),
                                 ABSENT));
    } while (cells != was);
    return cells;
}

static void
write_these(pTHX_ rhei *r, state *s, set_t cells, value_t v)
{
    set_t to = without(aTHX_ r, cells, ABSENT);
    members m;
    bool sure;
    U32 i;
    atom a;
    pin *p;
    const bool is_first = !r->edits;
    if (s->dead)
        return;
    to = made_now(aTHX_ r, s, to);
    m = r->sets[to];
    sure = m.n == 1 && !r->atoms[m.at[0]].many;
    /* it may be a constant */
    EACH (r, to, i, a)
        if (r->atoms[a].fixed) {
            may_die(aTHX_ r, s);
            break;
        }
    m = r->sets[to];
    if (v.type & REF_)
        mark_taken(r, texts_only(aTHX_ r, v.set, FALSE));
    if (m.n == 1 && r->atoms[m.at[0]].how == BY_MATCH) {
        s->dead = TRUE;
        return;
    }
    if (is_first)
        edit_map(aTHX_ r);
    for (i = 0; i < m.n; i++) {
        const value_t new = in_env(r, m.at[i]) ? as_env(v) : v;
        written_now(aTHX_ r, m.at[i]);
        stores(aTHX_ r, m.at[i]);
        r->raw = m.at[i] == WORLD ? NULL : &new;
        put_value(aTHX_ r, s, m.at[i],
                  sure ? new
                       : join(aTHX_ r, content(aTHX_ r, s, m.at[i]), new));
        r->raw = NULL;
        /* what was read from it, but not yet used */
        for (p = r->pins; p; p = p->up) {
            int k;
            for (k = 0; k < p->n; k++) {
                item *it;
                for (it = p->is[k].first; it; it = it->next) {
                    U32 j;
                    if (it->e.fixed && has_atom(r, it->e.cells, m.at[i]))
                        it->e.v = join(aTHX_ r, it->e.v, v);
                    if (it->list)
                        for (j = 0; j < it->list->n + 2; j++) {
                            entry *e = j < it->list->n
                                           ? &it->list->at[j]
                                           : &it->list->rest[j - it->list->n];
                            if (e->fixed && has_atom(r, e->cells, m.at[i]))
                                e->v = join(aTHX_ r, e->v, v);
                        }
                }
            }
        }
    }
    if (is_first)
        r->edits = NULL;
    if (s->facts)
        forget(aTHX_ r, s, to);
    /* $#a: the array is longer or shorter then */
    for (i = 0; i < m.n; i++)
        if (r->atoms[m.at[i]].how == BY_LAST) {
            const atom array = (atom)r->atoms[m.at[i]].a;
            lose_any(aTHX_ r, s, array);
            push_value(aTHX_ r, s, array, of_type(UNDEF), FALSE);
        }
}

static void
write_cells(pTHX_ rhei *r, state *s, set_t cells, value_t v)
{
    set_t all, was;
    U32 i;
    atom a;
    write_these(aTHX_ r, s, cells, v);
    if (s->dead)
        return;
    all = made_now(aTHX_ r, s, without(aTHX_ r, cells, ABSENT));
    /* the strings that a substr is a piece of. (It may be of a piece again,
     * and round in a sub that calls itself) */
    do {
        was = all;
        EACH (r, was, i, a)
            if (r->atoms[a].how == BY_PIECE)
                all = both(aTHX_ r, all, just(aTHX_ r, (atom)r->atoms[a].a));
        if (all != was)
            all = made_now(aTHX_ r, s, all);
    } while (all != was);
    EACH (r, all, i, a)
        if (r->atoms[a].how == BY_PIECE) {
            write_these(aTHX_ r, s, both(aTHX_ r, all, just(aTHX_ r, WORLD)),
                        of_type(STR));
            break;
        }
}

static void
forget_path(pTHX_ rhei *r, state *s, atom path)
{
    const fact *f, *keep = NULL;
    for (f = s->facts; f && f->path != path; f = f->next)
        NOOP;
    if (!f)
        return;
    for (f = s->facts; f; f = f->next)
        if (f->path != path) {
            fact *copy = TAKE(&r->scratch, 1, fact);
            *copy = *f;
            copy->next = (fact *)keep;
            keep = copy;
        }
    s->facts = keep;
}

static void
know_that(pTHX_ rhei *r, state *s, const item *i, value_t v)
{
    const members m = r->sets[i->e.cells];
    fact *f;
    U32 k;
    if (s->dead || i->kind != ONE || i->e.fixed || !i->e.cells || is_old(r, i))
        return;
    for (k = 0; k < m.n; k++)
        if (r->atoms[m.at[k]].weak && v.type)
            v = with_type(aTHX_ r, v, UNDEF);
    /* it changes with what it stands for */
    for (k = 0; k < m.n; k++)
        if (r->atoms[m.at[k]].how == BY_WRITE)
            return;
    if (m.n == 1 && !r->atoms[m.at[0]].many && m.at[0] != ABSENT) {
        put_value(aTHX_ r, s, m.at[0], v);
        return;
    }
    if (i->holder && !r->atoms[i->holder].many && !(v.type & UNDEFS)
        && has_atom(r, i->e.cells, ABSENT)
        && cells_of_part(aTHX_ r, s, i->holder, i->part)
               == i->e.cells) { /* the part is there */
        const set_t cells = without(aTHX_ r, i->e.cells, ABSENT);
        const fact *was = s->facts;
        put_part(aTHX_ r, s, i->holder, i->part, cells);
        s->facts = was;
        if (r->sets[cells].n == 1 && !r->atoms[r->sets[cells].at[0]].many) {
            put_value(aTHX_ r, s, r->sets[cells].at[0], v);
            return;
        }
    }
    if (i->holder && !r->atoms[i->holder].many && !(v.type & ~UNDEFS)
        && has_atom(r, i->e.cells, ABSENT)
        && cells_of_part(aTHX_ r, s, i->holder, i->part)
               == i->e.cells) { /* it is not there, or it is one that may be
                                   undef */
        const fact *was = s->facts;
        set_t cells = i->e.cells;
        U32 k;
        atom c;
        EACH (r, i->e.cells, k, c)
            if (c != WORLD && !(content(aTHX_ r, s, c).type & UNDEFS))
                cells = without(aTHX_ r, cells, c);
        put_part(aTHX_ r, s, i->holder, i->part, cells);
        s->facts = was;
    }
    for (k = 0; k < m.n; k++)
        if (r->atoms[m.at[k]].of_sig || late_leaf(r, m.at[k]))
            return;
    if (r->nlate || r->is_late) {
        atom a, p;
        U32 j;
        EACH (r, i->needs, k, a) {
            if (late_leaf(r, a))
                return;
            if (a == MATCHED)
                EACH (r, name_now(r, s, MATCHED), j, p)
                    if (r->atoms[p].matches_late)
                        return;
        }
    }
    if (!i->path)
        return;
    forget_path(aTHX_ r, s, i->path);
    f = TAKE(&r->scratch, 1, fact);
    f->path = i->path;
    f->cells =
        i->holder ? cells_of_part(aTHX_ r, s, i->holder, i->part) : i->e.cells;
    f->needs = i->needs;
    f->v = v;
    f->next = (fact *)s->facts;
    s->facts = f;
}

/* What is read there is this, as a test or a write tells. That is no write. */
static void
know(pTHX_ rhei *r, state *s, const item *i, value_t v)
{
    const bool is_late = r->is_late;
    r->is_late = FALSE;
    know_that(aTHX_ r, s, i, v);
    r->is_late = is_late;
}

/* A write to where an item was read. */
static void
write_item(pTHX_ rhei *r, state *s, item *i, value_t v)
{
    item now = *i;
    bool old = is_old(r, i);
    U32 k;
    atom a;
    EACH (r, i->e.cells, k, a)
        if (in_env(r, a)) {
            v = as_env(v);
            break;
        }
    /* (where the item was read before, it has the value of then) */
    now.e.v = v;
    now.e.fixed = FALSE;
    i->e = now.e;
    /* it writes its own key */
    EACH (r, i->e.cells, k, a)
        if (has_atom(r, i->via, a))
            old = TRUE;
    write_cells(aTHX_ r, s, i->e.cells, v);
    now.born = r->now;
    if (old)
        return;
    *i = now; /* that was its own write */
    if (i->path && r->sets[i->e.cells].n != 1
        && !has_atom(r, i->e.cells, WORLD))
        know(aTHX_ r, s, i, v);
}

/* A cell for each entry of a list, as an alias needs one. The values get one
 * of their own, at this op. */
static set_t
alias_of(pTHX_ rhei *r, state *s, const entry *e, const op_t *o, U32 which,
         bool many)
{
    /* an element that is not there, which gives undef */
    const bool may_lack = has_atom(r, e->cells, ABSENT);
    set_t cells = without(aTHX_ r, e->cells, ABSENT);
    if (!cells || e->mixed || may_lack) {
        const value_t v = may_lack ? with_type(aTHX_ r, e->v, UNDEF) : e->v;
        const atom cell = at_op(aTHX_ r, o, CELL, which);
        if (many)
            (void)now_many(r, cell);
        if (which >= 1 << 8)
            r->atoms[cell].passed = !r->atoms[cell].leaked;
        r->quiet = TRUE;
        make(aTHX_ r, s, cell);
        r->quiet = FALSE;
        put_value(aTHX_ r, s, cell, v);
        has_value_now(aTHX_ r, s, cell);
        r->atoms[cell].fixed = TRUE;
        if (v.type & REF_)
            mark_taken(r, texts_only(aTHX_ r, v.set, FALSE));
        cells = both(aTHX_ r, cells, just(aTHX_ r, cell));
    }
    mark_taken(r, cells);
    return cells;
}

static void
clear_container(pTHX_ rhei *r, state *s, set_t holders)
{
    U32 i;
    atom a;
    EACH (r, holders, i, a)
        if (a != WORLD && a != ABSENT) {
            const shape *none = new_shape(aTHX_ r, 0);
            if (r->sets[holders].n > 1 || r->atoms[a].many) {
                const bool grew = r->grew;
                none = (r->atoms[a].kind == HASH ? meet_hashes : meet_arrays)(
                    aTHX_ r, parts(r, s, a), none);
                r->grew = grew;
            }
            put_shape(aTHX_ r, s, a, none);
        }
}

/* One more at the end of an array. */
static void
push_value(pTHX_ rhei *r, state *s, atom array, value_t v, bool surely)
{
    const shape *h = parts(r, s, array);
    bool exact;
    U32 n = least_of(r, s, array, &exact), i;
    atom cell;
    if (array == WORLD) {
        write_cells(aTHX_ r, s, just(aTHX_ r, WORLD), v);
        return;
    }
    if (exact && surely && n < MOST_AT) {
        r->quiet = TRUE;
        cell = new_cell(aTHX_ r, s, array, n);
        r->quiet = FALSE;
        put_part(aTHX_ r, s, array, n, just(aTHX_ r, cell));
        write_cells(aTHX_ r, s, just(aTHX_ r, cell), v);
        has_value_now(aTHX_ r, s, cell);
        return;
    }
    { /* it may be at any place from n on */
        shape *to =
            new_shape(aTHX_ r, h->n > n || n >= MOST_AT ? h->n : n + 1);
        const bool was = cBOOL(
            leaf_at(r, s, atom_by(aTHX_ r, BY_PART, CELL, array, THE_REST)));
        cell = atom_by(aTHX_ r, BY_PART, CELL, array, THE_REST);
        if (!was || !has_atom(r, cells_in(aTHX_ r, s, array), cell)) {
            leaf *l = new_leaf(aTHX_ r, NULL, cell);
            l->v = NOTHING_YET;
            if (!was || !in_use(aTHX_ r, s, cell))
                put(aTHX_ r, s, l);
        }
        for (i = 0; i < to->n; i++) {
            to->at[i].part = i;
            to->at[i].cells =
                i < h->n ? h->at[i].cells : maybe_not(aTHX_ r, h->rest);
            if (i >= n)
                to->at[i].cells =
                    both(aTHX_ r, to->at[i].cells, just(aTHX_ r, cell));
        }
        if (surely && n < to->n && !r->atoms[array].many)
            to->at[n].cells = without(aTHX_ r, to->at[n].cells, ABSENT);
        to->rest = both(aTHX_ r, h->rest, just(aTHX_ r, cell));
        put_shape(aTHX_ r, s, array, to);
        write_cells(aTHX_ r, s, just(aTHX_ r, cell), v);
    }
}

/* The values of a list become those of an array, after what it has. */
static void
push_list(pTHX_ rhei *r, state *s, set_t arrays, const list_t *l)
{
    U32 i, k;
    atom a;
    EACH (r, arrays, i, a) {
        const bool surely = r->sets[arrays].n == 1;
        if (a == ABSENT)
            continue;
        for (k = 0; k < l->n; k++)
            push_value(aTHX_ r, s, a, read_entry(aTHX_ r, s, &l->at[k]),
                       surely && k < l->always);
        if (l->more)
            for (k = 0; k < 2; k++)
                if (l->rest[k].v.type || l->rest[k].cells)
                    push_value(aTHX_ r, s, a,
                               read_entry(aTHX_ r, s, &l->rest[k]), FALSE);
    }
}

/* One pair of a hash. The key may be one of several, or any. */
static void
put_pair(pTHX_ rhei *r, state *s, atom hash, value_t key, value_t v,
         bool surely)
{
    set_t texts;
    U32 i;
    atom t;
    if (hash == WORLD) {
        write_cells(aTHX_ r, s, just(aTHX_ r, WORLD), v);
        return;
    }
    if (!known_texts(aTHX_ r, key, &texts)) {
        const set_t cells = vivify_part(aTHX_ r, s, hash, THE_REST, FALSE);
        write_cells(aTHX_ r, s, maybe_not(aTHX_ r, cells), v);
        return;
    }
    surely = surely && r->sets[texts].n == 1 && !r->atoms[hash].many;
    EACH (r, texts, i, t) {
        const set_t was = cells_of_part(aTHX_ r, s, hash, t);
        const atom cell = atom_by(aTHX_ r, BY_PART, CELL, hash, t);
        if (surely) {
            r->quiet = TRUE;
            if (!has_atom(r, was, cell) || r->sets[was].n > 1)
                make(aTHX_ r, s, cell);
            r->quiet = FALSE;
            put_part(aTHX_ r, s, hash, t, just(aTHX_ r, cell));
            write_cells(aTHX_ r, s, just(aTHX_ r, cell), v);
            has_value_now(aTHX_ r, s, cell);
        }
        else {
            if (!has_atom(r, was, cell)) {
                leaf *l = new_leaf(aTHX_ r, NULL, cell);
                l->v = NOTHING_YET;
                if (leaf_at(r, s, cell) && r->atoms[cell].taken
                    && !r->atoms[cell].many && in_use(aTHX_ r, s, cell))
                    age(aTHX_ r, s, cell);
                if (!r->atoms[cell].many || !leaf_at(r, s, cell))
                    put(aTHX_ r, s, l);
            }
            put_part(aTHX_ r, s, hash, t,
                     both(aTHX_ r, was, just(aTHX_ r, cell)));
            put_value(aTHX_ r, s, cell,
                      join(aTHX_ r, content(aTHX_ r, s, cell), v));
            if (v.type & REF_)
                mark_taken(r, texts_only(aTHX_ r, v.set, FALSE));
        }
    }
}

/* The items as they are now. No later write changes them. */
static items
settle(pTHX_ rhei *r, const state *s, items is)
{
    items to = NOTHING;
    const item *i;
    for (i = is.first; i; i = i->next) {
        item *it = add_item(aTHX_ r, &to), one = *i;
        U32 k;
        one.next = NULL;
        if (one.kind == ONE) {
            items just_it;
            just_it.first = just_it.last = &one;
            one.e = entry_of(scalar_of(aTHX_ r, s, just_it));
        }
        else if (one.kind == PAIRS) {
            one.settled = TAKE(&r->scratch, one.pairs->n + 1, value_t);
            for (k = 0; k <= one.pairs->n; k++)
                one.settled[k] =
                    contents(aTHX_ r, s,
                             without(aTHX_ r,
                                     k < one.pairs->n ? one.pairs->at[k].cells
                                                      : one.pairs->rest,
                                     ABSENT));
        }
        else {
            items just_it;
            just_it.first = just_it.last = &one;
            one.list = read_list(aTHX_ r, s, just_it);
        }
        one.path = 0;
        *it = one;
    }
    return to;
}

static list_t *
settled_pairs(pTHX_ rhei *r, const item *it)
{
    list_t *l = pairs_list(aTHX_ r, it->pairs);
    value_t v = NOTHING_YET;
    U32 k;
    for (k = 0; k <= it->pairs->n; k++)
        v = join(aTHX_ r, v, it->settled[k]);
    l->rest[1] = entry_of(v);
    if (l->n)
        l->at[1] = l->rest[1];
    return l;
}

/* A hash gets the pairs of a settled list, on top of what it has. */
static void
put_pairs(pTHX_ rhei *r, state *s, set_t hashes, const items *from)
{
    U32 i, k;
    atom h;
    EACH (r, hashes, i, h) {
        const bool one = r->sets[hashes].n == 1;
        /* the items since the last whole pair */
        items run = NOTHING;
        const item *it;
        bool lost = FALSE; /* nobody knows what is a key */
        value_t any = NOTHING_YET;
        if (h == ABSENT)
            continue;
        for (it = from->first; it; it = it->next) {
            list_t *l;
            if (it->kind == PAIRS && !run.first && !lost) {
                for (k = 0; k < it->pairs->n; k++)
                    put_pair(
                        aTHX_ r, s, h,
                        key_value(aTHX_ r, it->pairs->at[k].part),
                        it->settled[k],
                        one && !has_atom(r, it->pairs->at[k].cells, ABSENT));
                if (it->pairs->rest)
                    put_pair(aTHX_ r, s, h, of_type(STR), it->settled[k],
                             FALSE);
                continue;
            }
            {
                item *copy = add_item(aTHX_ r, &run), *next = copy->next;
                *copy = *it;
                copy->next = next;
                if (it->kind == PAIRS) {
                    copy->kind = LIST;
                    copy->list = settled_pairs(aTHX_ r, it);
                }
            }
            l = read_list(aTHX_ r, s, run);
            if (lost) {
                const entry e = list_any(aTHX_ r, l);
                any = join(aTHX_ r, any, e.v);
                run = NOTHING;
                continue;
            }
            /* its value comes next */
            if (l->parity == 2 && it->next)
                continue;
            for (k = 0; k < l->n; k += 2) {
                const entry v = list_at(aTHX_ r, l, k + 1);
                put_pair(aTHX_ r, s, h, l->at[k].v,
                         k + 1 < l->n || l->more || it->next ? v.v
                                                             : of_type(UNDEF),
                         one && k < l->always);
            }
            if (l->more && l->rest[l->n & 1].v.type) {
                const entry k_ = l->rest[l->n & 1], v_ = l->rest[!(l->n & 1)];
                put_pair(aTHX_ r, s, h, k_.v,
                         l->parity == 1 ? v_.v
                                        : with_type(aTHX_ r, v_.v, UNDEF),
                         FALSE);
            }
            if (l->parity != 1 && it->next) {
                lost = TRUE;
                any = NOTHING_YET;
                any = join(aTHX_ r, any, list_any(aTHX_ r, l).v);
            }
            run = NOTHING;
        }
        if (lost)
            put_pair(aTHX_ r, s, h, any, with_type(aTHX_ r, any, UNDEF),
                     FALSE);
    }
}

/* ---- what an operator takes */

/* The qr that made it, if one did. */
static const op_t *
from_qr(const rhei *r, atom a)
{
    while (r->atoms[a].how == BY_OLD)
        a = (atom)r->atoms[a].a;
    return r->atoms[a].kind == CELL && r->atoms[a].how == BY_OP
                   && (INT2PTR(const op_t *, r->atoms[a].a))->type == OP_QR
               ? INT2PTR(const op_t *, r->atoms[a].a)
               : NULL;
}

static bool
is_qr(const rhei *r, atom a) /* or one that was there before the program ran */
{
    if (from_qr(r, a))
        return TRUE;
    while (r->atoms[a].how == BY_OLD)
        a = (atom)r->atoms[a].a;
    return r->atoms[a].kind == CELL && r->atoms[a].how == BY_SV
           && SvTYPE(INT2PTR(const SV *, r->atoms[a].a)) == SVt_REGEXP;
}

/* The type of a value, with what its references lead to. */
static type_t
look_(pTHX_ rhei *r, const state *s, value_t v)
{
    type_t t = v.type & ~(REF_ | LISTED | CLEAN);
    U32 i, k;
    atom a, c;
    bool some = FALSE; /* one of them is there */
    if (v.type & REF_)
        EACH (r, v.set, i, a)
            if (leaf_at(r, s, a))
                some = TRUE;
    if (v.type & REF_)
        EACH (r, v.set, i, a) {
            const leaf *l;
            const int kind = r->atoms[a].kind;
            if (kind == TEXT || v.type & WILD)
                continue;
            if (is_qr(r, a)) {
                t |= QR_;
                continue;
            }
            l = leaf_at(r, s, a);
            /* there is no older one */
            if (!l && some && r->atoms[a].how == BY_OLD)
                continue;
            if (kind == FIELDS) {
                t |= OBJ;
                continue;
            }
            /* perl looks at what is in the variable */
            if (kind == CELL
                && !(l && l->classes && !has_atom(r, l->classes, ABSENT))) {
                const type_t held = content(aTHX_ r, s, a).type;
                t |= (held & GLOB ? GREF : NONE)
                     | (held & ~(GLOB | LISTED) || !held ? SREF : NONE);
            }
            else if (!l || !l->classes || has_atom(r, l->classes, ABSENT))
                t |= kind == ARRAY   ? AREF
                     : kind == HASH  ? HREF
                     : kind == CODE  ? CREF
                     : kind == GLOB_ ? GREF
                                     : SREF;
            if (l)
                EACH (r, l->classes, k, c)
                    if (c != ABSENT)
                        t |= kind == ARRAY ? AOBJ : kind == HASH ? HOBJ : OBJ;
        }
    return t;
}

#define look(r, s, v) look_(aTHX_ r, s, v)
#define NOT_A_NUMBER      \
    (UNDEFS | WORD | WILD \
     | KNOWN) /* what does not fit there: perl warns, or takes an address */
#define NOT_A_STRING (UNDEFS | WILD | (KNOWN & ~QR_))
#define MAYBE_NONE(l) \
    ((l)->always ? NONE : DUAL) /* an empty list is no error */
#define MAYBE_NUMBER (STR | DUAL | GLOB)
#define MAYBE_STRING (DUAL | GLOB)

/* Keeps what an op of a sub reads, apart for each call that the sub is read
 * for. */
static void
note_read(pTHX_ rhei *r, op_t *k, type_t t)
{
    struct read *of = k->reads;
    tell_deed(aTHX_ r, IS_READ_BY, k, of_type(t), NULL, 0, FALSE);
    if (!r->caller
        || !(k->type == OP_PADSV || k->type == OP_AELEM
             || k->type == OP_SHIFT)) {
        k->untold |= t;
        return;
    }
    while (of && of->call != r->caller)
        of = of->next;
    if (!of) {
        struct read **at = &k->reads;
        while (*at)
            at = &(*at)->next;
        *at = of = TAKE(&r->memory, 1, struct read);
        of->call = r->caller;
    }
    of->has |= t;
}

static void
takes_it(pTHX_ rhei *r, op_t *kid, const op_t *taker, type_t t, type_t bad,
         type_t may)
{
    kid->taker = taker;
    /* another turn or call may add to it, so the answer waits */
    kid->has |= t;
    kid->bad = bad;
    kid->may = may;
    note_read(aTHX_ r, kid, t);
}
#define takes(kid, taker, t, bad, may) \
    takes_it(aTHX_ r, kid, taker, t, bad, may)

/* What the operator takes from this kid. */
static value_t
taken(pTHX_ rhei *r, const state *s, op_t *kid, const op_t *taker, items is,
      type_t bad, type_t may)
{
    const value_t v = scalar_of(aTHX_ r, s, is);
    takes(kid, taker, look(r, s, v), bad, may);
    return v;
}

/* perl warns once for a string that is no number. From then on the variable
 * has its number too. */
/* The operator took any of these as numbers. */
static void
all_converted(pTHX_ rhei *r, state *s, items is)
{
    const item *i;
    U32 k, n;
    atom c;
    for (i = is.first; i; i = i->next) {
        const list_t *l = i->list;
        for (k = 0; k < (i->kind == LIST ? l->n + 2 : 1); k++) {
            const entry *e = i->kind != LIST ? &i->e
                             : k < l->n      ? &l->at[k]
                                             : &l->rest[k - l->n];
            EACH (r, e->cells, n, c)
                if (c != ABSENT) {
                    value_t v = content(aTHX_ r, s, c);
                    if (!(v.type & WORD))
                        continue;
                    v.type = (v.type & ~CLEAN) | STR;
                    put_value(aTHX_ r, s, c, v);
                }
        }
        if (i->path)
            forget_path(aTHX_ r, s, i->path);
    }
}

static void
converted(pTHX_ rhei *r, state *s, items is)
{
    const item *i = is.last;
    const fact *f;
    value_t v;
    U32 k;
    atom c;
    if (!i || i->kind != ONE)
        return;
    if (i->path && (f = fact_of(aTHX_ r, s, i)) && f->v.type & WORD)
        forget_path(aTHX_ r, s, i->path);
    EACH (r, i->e.cells, k, c) {
        v = content(aTHX_ r, s, c);
        if (c == ABSENT || !(v.type & WORD))
            continue;
        v.type = (v.type & ~CLEAN) | STR;
        if (!i->e.fixed && r->sets[i->e.cells].n == 1 && !r->atoms[c].many)
            v.type &= ~WORD;
        put_value(aTHX_ r, s, c, v);
    }
}

/* What an arithmetic operator gives. */
static type_t
sum_of(OPCODE type, type_t a, type_t b)
{
    const type_t both = (a | b) & ~(LISTED | CLEAN);
    const bool inf_and_inf = a & b & INF_,
               inf_and_int = (a & INF_ && b & (WHOLE | UNDEFS))
                             || (b & INF_ && a & (WHOLE | UNDEFS));
    switch (type) {
    case OP_ADD:
    case OP_SUBTRACT:
    case OP_MULTIPLY:
        if (both & ~(WHOLE | UNDEFS | INF_ | NAN_))
            return FLOAT;
        return INF_
               | (a & (WHOLE | UNDEFS) && b & (WHOLE | UNDEFS) ? INT : NONE)
               | (both & NAN_
                          || (type == OP_MULTIPLY ? inf_and_int : inf_and_inf)
                      ? NAN_
                      : NONE);
    case OP_MODULO:
        return both & ~(WHOLE | UNDEFS) ? FLOAT : INT;
    case OP_DIVIDE:
    case OP_POW:
        return FLOAT;
    case OP_NCMP:
        return both & ~(WHOLE | UNDEFS | INF_) ? INT | UNDEF : INT;
    case OP_I_NCMP:
    case OP_SCMP:
    case OP_I_ADD:
    case OP_I_SUBTRACT:
    case OP_I_MULTIPLY:
    case OP_I_DIVIDE:
    case OP_I_MODULO:
        return INT;
    case OP_CONCAT:
        return STR;
    default:
        return BOOL_;
    }
}

/* What a variable has after ++ or --, and after a minus if `is_minus`. */
static type_t
step_of(type_t t, bool is_up, bool is_minus)
{
    type_t to = t & FLOAT;
    if (t & (UNDEFS | WHOLE | REFS))
        to |= INT;
    if (t & GLOB)
        to |= FLOAT | STR;
    if (t & (WORD | STR | DUAL))
        to |= is_up || is_minus ? STR | FLOAT : FLOAT;
    return to;
}

/* What is left of a value where a test of it holds, or fails. */
static value_t
that_is(pTHX_ rhei *r, value_t v, bool is_true, bool by_text)
{
    v = limit(aTHX_ r, v, is_true ? IF_TRUE : IF_FALSE);
    /* the texts are known: those that are so */
    if (by_text && v.type & LISTED) {
        const set_t texts = texts_only(aTHX_ r, v.set, TRUE);
        set_t kept = 0;
        U32 i;
        atom a;
        EACH (r, texts, i, a) {
            STRLEN len;
            const char *text = SvPV(r->atoms[a].text, len);
            const bool is_false = !len || (len == 1 && *text == '0');
            /* (-0 is false as a number) */
            if (is_false != is_true || (len == 2 && memEQ(text, "-0", 2)))
                kept = both(aTHX_ r, kept, just(aTHX_ r, a));
        }
        if (!kept)
            v = limit(aTHX_ r, v, ~(type_t)(TEXTS & ~BOOL_ & ~DUAL));
        else if (kept != texts)
            v.set = both(aTHX_ r, texts_only(aTHX_ r, v.set, FALSE), kept);
    }
    return v;
}

static value_t
number_value(pTHX_ rhei *r, IV n)
{
    return of_text(aTHX_ r, sv_2mortal(newSViv(n)));
}

/* ---- the rules. Each reads an op as perl would run it, with types in place
 * of values. */

static void
no_rule(pTHX_ rhei *r, const op_t *o)
{
    if (o->type == OP_NULL)
        give_up(aTHX_ r, "no rule for %s",
                o->was < MAXO ? PL_op_name[o->was] : "an op");
    else
        give_up(aTHX_ r, "no rule for %s", PL_op_name[o->type]);
}

static int
want_of(const rhei *r, const op_t *o)
{
    const int want = o->flags & OPf_WANT;
    return want == OPf_WANT_VOID     ? G_VOID
           : want == OPf_WANT_SCALAR ? G_SCALAR
           : want == OPf_WANT_LIST   ? G_LIST
                                     : r->want;
}

/* What `is` has is still in use while something else runs. */
#define HOLD(r, p, is_, n_) \
    STMT_START              \
    {                       \
        (p).is = (is_);     \
        (p).n = (n_);       \
        (p).up = (r)->pins; \
        (r)->pins = &(p);   \
    }                       \
    STMT_END
#define LET_GO(r, p) ((r)->pins = (p).up)

/* The ops from k on, one after another. The last one gives the value. */
static items
statements(pTHX_ rhei *r, state *s, op_t *k)
{
    items is = NOTHING;
    if (k && k->type == OP_METHSTART && k->is_list && r->want == G_LIST)
        return op(aTHX_ r, s, k);
    for (; k; k = k->sibling) {
        if (IS_STATEMENT(k))
            r->label = k->label;
        if (IS_STATEMENT(k) || k->type == OP_ENTER || k->type == OP_ENTERTRY
            || k->type == OP_UNSTACK)
            continue;
        is = op(aTHX_ r, s, k);
    }
    return is;
}

/* What a scope gives. Perl may copy it on the way out or give the variable
 * itself, so it is what is there now or later. */
/* the last: the body of a loop, which gives `my` and `local` back, but not the
 * last match */
enum { NO_SCOPE, SCOPE, SCOPE_OF_NAMES };

static items
block_of(pTHX_ rhei *r, state *s, op_t *first, int has_scope)
{
    const int depth = DEPTH(s);
    const knowledge known = known_now(r, s);
    items is;
    const undo *u;
    const op_t *k;
    pin p;
    for (k = first; k && !k->has_match; k = k->sibling)
        NOOP;
    /* a block gives back the last match */
    if (k && has_scope == SCOPE)
        keep_name(aTHX_ r, s, MATCHED);
    is = statements(aTHX_ r, s, first);
    if (s->dead)
        return NOTHING;
    if (!has_scope) {
        for (u = s->undo; u && u->depth > depth; u = u->next)
            if (u->block) {
                give_up(
                    aTHX_ r,
                    "a defer block that perl runs after the block it is in");
                return NOTHING;
            }
        return is; /* what else is open there stays so */
    }
    is = one_of(aTHX_ r, &s, &is, 1);
    /* perl may give a copy */
    if (is.first && is.first->kind == ONE)
        is.first->e.mixed = TRUE;
    else if (is.first && is.first->kind == LIST) {
        list_t *l = is.first->list;
        U32 i;
        for (i = 0; i < l->n + 2; i++)
            (i < l->n ? &l->at[i] : &l->rest[i - l->n])->mixed = TRUE;
    }
    HOLD(r, p, &is, 1);
    unwind(aTHX_ r, s, depth);
    LET_GO(r, p);
    if (k)
        known_still(aTHX_ r, s, &known);
    return is;
}

static int
kids(const op_t *k)
{
    int n = 1; /* (one to spare, as there may be none) */
    for (; k; k = k->sibling)
        n++;
    return n;
}

/* The kids from k up to `end`, each for itself. All are held while the next
 * one runs. */
static items *
each_of(pTHX_ rhei *r, state *s, op_t *k, const op_t *end)
{
    items *is = TAKE(&r->scratch, kids(k), items);
    pin p;
    int i;
    HOLD(r, p, is, 0);
    for (i = 0; k != end; k = k->sibling, i++) {
        is[i] = op(aTHX_ r, s, k);
        p.n = i + 1;
    }
    LET_GO(r, p);
    return is;
}

/* All kids: a list. */
static items
all_of(pTHX_ rhei *r, state *s, op_t *k)
{
    items all = NOTHING, *is = each_of(aTHX_ r, s, k, NULL);
    for (; k; k = k->sibling, is++)
        append(&all, *is);
    return all;
}

/* -- names */

static items follow_ref(pTHX_ rhei *r, state *s, op_t *o, int kind);
static bool makes_ref(const op_t *o);
static bool is_hash(const op_t *o);
static bool is_holder(const op_t *o);
static bool is_target(const op_t *o);
static items holders(pTHX_ rhei *r, state *s, op_t *o);
static void lose_any(pTHX_ rhei *r, state *s, atom h);
static items call_sub(pTHX_ rhei *r, state *s, atom code, const items *args,
                      const op_t *o, int want);

/* What a name leads to. One that leads nowhere gets its first thing, or one
 * more like it. */
static set_t
lead(pTHX_ rhei *r, state *s, int var)
{
    const var_t *v = &r->vars[var];
    set_t now = name_now(r, s, v->key);
    if (!now || has_atom(r, now, ABSENT)) {
        /* it may be there already */
        if (now && without(aTHX_ r, now, ABSENT))
            r->atoms[v->own].taken = TRUE;
        make(aTHX_ r, s, v->own);
        now = both(aTHX_ r, without(aTHX_ r, name_now(r, s, v->key), ABSENT),
                   just(aTHX_ r, v->own));
        put_name(aTHX_ r, s, v->key, now);
    }
    return now;
}

/* `my`: the variable is new, unless it was read before its `my` ran. It is
 * gone at the end of the scope. */
static void
open_my(pTHX_ rhei *r, state *s, const op_t *o, int var)
{
    undo *u;
    set_t now;
    U32 i;
    atom a;
    /* (what a BEGIN block put there stays) */
    if (r->vars[var].is_state
        || (r->vars[var].is_set && !r->vars[var].in_loop))
        return;
    now = name_now(r, s, r->vars[var].key);
    if (!now || has_atom(r, now, ABSENT))
        now = lead(aTHX_ r, s, var);
    /* what was there before is still there */
    EACH (r, now, i, a)
        if (r->atoms[a].kind == CELL && o != r->written) {
            const value_t v =
                limit(aTHX_ r, content(aTHX_ r, s, a), ~(type_t)UNDEFS);
            put_value(aTHX_ r, s, a, with_type(aTHX_ r, v, UNSET));
        }
    u = open_undo(aTHX_ r, s);
    u->name = r->vars[var].key;
}

/* The things that a variable op names, with its `my` or `local`. */
static bool
may_write(const char *name)
{
    static const char *const ONES[] = {"$/", "$\\", "$,",  "$|",  "$@", "$!",
                                       "$?", "$0",  "$^W", "$\"", "$."};
    unsigned i;
    for (i = 0; i < C_ARRAY_LENGTH(ONES); i++)
        if (strEQ(name, ONES[i]))
            return TRUE;
    return FALSE;
}

static set_t
things_of(pTHX_ rhei *r, state *s, const op_t *o)
{
    const int var = o->var;
    const var_t *v = &r->vars[var];
    if (o->private & OPpLVAL_INTRO) {
        if (v->pad)
            open_my(aTHX_ r, s, o, var);
        else if (v->perls && may_write(v->name))
            NOOP; /* one place stands for all that it ever has */
        else if (v->perls)
            give_up(aTHX_ r, "local %s", v->name);
        else {
            const atom new = at_op(aTHX_ r, o, kind_of_name(v->name[0]), 0);
            lead(aTHX_ r, s, var);
            keep_name(aTHX_ r, s, v->key);
            r->atoms[new].taken = TRUE;
            make(aTHX_ r, s, new);
            if (r->atoms[new].kind == CELL)
                put_value(aTHX_ r, s, new, of_type(UNSET));
            put_name(aTHX_ r, s, v->key, just(aTHX_ r, new));
        }
    }
    return s->dead || r->gave_up ? 0 : lead(aTHX_ r, s, var);
}

/* -- references */

/* A reference to one of these. */
static value_t
refs_to(pTHX_ rhei *r, set_t to)
{
    value_t v;
    v.set = without(aTHX_ r, without(aTHX_ r, to, ABSENT), WORLD);
    v.type = (v.set ? REF_ : NONE) | (has_atom(r, to, WORLD) ? WILD : NONE);
    mark_taken(r, v.set);
    return v;
}

/* What a reference leads to, if it is one to this kind of thing. *fits: what
 * the value is then. */
static set_t
led_to(pTHX_ rhei *r, value_t v, int kind, value_t *fits)
{
    U32 i;
    atom a;
    set_t to;
    pile all;
    pile_start(&all);
    EACH (r, v.set, i, a)
        if (r->atoms[a].is_stash)
            give_up(aTHX_ r, "a use of the names of a package");
    EACH (r, v.set, i, a)
        if (r->atoms[a].kind == kind)
            pile_on(aTHX_ &all, &a, 1);
    to = pile_done(aTHX_ r, &all);
    *fits = refs_to(aTHX_ r, to);
    if (v.type & WILD) {
        fits->type |= WILD;
        to = both(aTHX_ r, to, just(aTHX_ r, WORLD));
    }
    return to;
}

static type_t
kind_as_type(int kind)
{
    return kind == ARRAY  ? AREF | AOBJ
           : kind == HASH ? HREF | HOBJ
           : kind == CODE ? CREF | OBJ
                          : SREF | GREF | OBJ;
}

/* -- globs */

/* What stands for a glob that has its names, or 0. */
static atom
glob_atom(pTHX_ rhei *r, GV *gv)
{
    if (gv && GvNAMELEN(gv) > 2
        && strEQ(GvNAME(gv) + GvNAMELEN(gv) - 2, "::")) {
        give_up(aTHX_ r, "a use of the names of a package");
        return 0;
    }
    return gv && slot_of(aTHX_ r, gv, '$') >= 0
               ? atom_by(aTHX_ r, BY_SV, GLOB_, PTR2UV(gv), 0)
               : 0;
}

/* The variable of that kind of the glob, or -1 for a glob without a name. */
static int
slot_by(pTHX_ const rhei *r, atom glob, char sigil)
{
    return r->atoms[glob].how == BY_SV
               ? slot_of(aTHX_ r,
                         true_glob(INT2PTR(const SV *, r->atoms[glob].a)),
                         sigil)
               : -1;
}

/* What a name leads to now. A sub is not made by asking for it. */
static set_t
slot_now(pTHX_ rhei *r, state *s, int var)
{
    set_t now;
    if (r->vars[var].name[0] != '&')
        return lead(aTHX_ r, s, var);
    now = name_now(r, s, r->vars[var].key);
    return now ? now : just(aTHX_ r, ABSENT);
}

/* What the name of a sub leads to now, or 0 if it is still what perl found
 * there when it compiled the program. */
static set_t
changed_sub(pTHX_ const rhei *r, const state *s, const SV *callee)
{
    const GV *gv = !callee                ? NULL
                   : isGV_with_GP(callee) ? (const GV *)callee
                                          : CvGV((CV *)callee);
    const int var = slot_of(aTHX_ r, gv, '&');
    const set_t now = var < 0 ? 0 : name_now(r, s, r->vars[var].key);
    return now == (var < 0 ? 0 : r->vars[var].first) ? 0 : now;
}

static sub_t *sub_in_c(pTHX_ rhei *r, const CV *cv, bool is_new);

/* The name as perl finds it: in the package of the op, but for the names that
 * are always in main. */
static SV *
full_name(pTHX_ const op_t *o, SV *text)
{
    static const char *const MAINS[] = {"ENV",     "INC",    "ARGV",
                                        "ARGVOUT", "SIG",    "STDIN",
                                        "STDOUT",  "STDERR", "_"};
    const char *at = SvPV_nolen(text);
    unsigned i;
    if (memchr(at, 0, SvCUR(text)))
        return NULL;
    if (*at == '*' && SvCUR(text) > 2)
        at++;
    if (!isIDFIRST_utf8_safe((const U8 *)at, (const U8 *)SvEND(text))
        && strnNE(at, "::", 2))
        return NULL;
    if (strstr(at, "::") || strchr(at, '\''))
        return Perl_newSVpvf(aTHX_ "%s", at);
    for (i = 0; i < C_ARRAY_LENGTH(MAINS); i++)
        if (strEQ(at, MAINS[i]))
            return Perl_newSVpvf(aTHX_ "main::%s", at);
    return Perl_newSVpvf(
        aTHX_ "%s::%s",
        o->stash && HvNAME(o->stash) ? HvNAME(o->stash) : "main", at);
}

/* The glob with that name. If the program has not opened it, another process
 * must do that first: see can_read. */
static atom
glob_named(pTHX_ rhei *r, const op_t *o, SV *text)
{
    SV *name = full_name(aTHX_ o, text);
    atom a = 0;
    if (name) {
        sv_2mortal(name);
        if (SvUTF8(text))
            SvUTF8_on(name);
        a = glob_atom(aTHX_ r, gv_fetchsv(name, 0, SVt_PV));
        if (!a && r->wanted)
            av_push(r->wanted, newSVpvf("g%" SVf, SVfARG(name)));
    }
    if (!a)
        give_up(aTHX_ r, "a name that is made at run time");
    return a;
}

/* The globs that a value leads to: those without a name too, and WORLD if one
 * is not known. strict: a string leads nowhere. */
static set_t
globs_of(pTHX_ rhei *r, const op_t *o, value_t v, bool strict)
{
    set_t to = v.type & WILD ? just(aTHX_ r, WORLD) : 0;
    U32 i;
    atom a;
    EACH (r, v.set, i, a)
        if (r->atoms[a].kind == GLOB_)
            to = both(aTHX_ r, to, just(aTHX_ r, a));
    if (v.type & TEXTS && !(v.type & LISTED)) {
        if ((v.type & TEXTS & ~GLOB && !strict)) {
            give_up(aTHX_ r, "a name that is made at run time");
            return 0;
        }
        if (v.type & GLOB)
            to = both(aTHX_ r, to,
                      both(aTHX_ r, just(aTHX_ r, WORLD), r->gave_globs));
    }
    EACH (r, v.set, i, a)
        if (r->atoms[a].kind == TEXT
            && (v.type & GLOB && SvPV_nolen(r->atoms[a].text)[0] == '*'
                    ? TRUE
                    : !strict)) {
            const atom glob = glob_named(aTHX_ r, o, r->atoms[a].text);
            if (!glob)
                return 0;
            to = both(aTHX_ r, to, just(aTHX_ r, glob));
        }
    if (!strict && v.type & BOOL_)
        give_up(aTHX_ r, "a name that is made at run time");
    return to;
}

/* The globs in the variables that it leads to: perl takes a reference to such
 * a variable for one to the glob. */
static value_t
held_globs(pTHX_ rhei *r, const state *s, value_t v)
{
    value_t held = NOTHING_YET;
    U32 i;
    atom a;
    EACH (r, v.set, i, a)
        if (r->atoms[a].kind == CELL && !is_qr(r, a)) {
            const value_t has = content(aTHX_ r, s, a);
            if (!r->apart || (has.type & ANY) != ANY)
                held = join(aTHX_ r, held, limit(aTHX_ r, has, GLOB));
        }
    return held;
}

/* The globs of *x, *$x or *{"x"}. */
static set_t
globs_at(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *k = o->first;
    items is;
    value_t v;
    set_t to;
    const bool strict = cBOOL(o->private & HINT_STRICT_REFS);
    if (!k || k->sibling) {
        no_rule(aTHX_ r, o);
        return 0;
    }
    if (k->type == OP_GV) {
        const atom a = k->callee && isGV_with_GP(k->callee)
                           ? glob_atom(aTHX_ r, (GV *)k->callee)
                           : 0;
        if (!a)
            no_rule(aTHX_ r, o);
        return a ? just(aTHX_ r, a) : 0;
    }
    is = op(aTHX_ r, s, k);
    if (s->dead || r->gave_up)
        return 0;
    v = scalar_of(aTHX_ r, s, is);
    if (v.type & UNDEFS && !(r->apart && (v.type & ANY) == ANY)
        && (!strict || makes_ref(k) || o->flags & OPf_MOD)) {
        give_up(aTHX_ r, "undef as a glob");
        return 0;
    }
    to = globs_of(aTHX_ r, o, v, strict);
    if (!r->gave_up) {
        const value_t held = held_globs(aTHX_ r, s, v);
        if (held.type)
            to = both(aTHX_ r, to, globs_of(aTHX_ r, o, held, TRUE));
    }
    may_die(aTHX_ r, s);
    if (!to)
        s->dead = TRUE;
    return to;
}

/* A glob as a value: its name, as a string that starts with a star. One
 * without a name is only a glob. */
static value_t
glob_value(pTHX_ rhei *r, set_t globs)
{
    value_t v = NOTHING_YET;
    U32 i;
    atom a;
    EACH (r, globs, i, a) {
        value_t one = of_type(GLOB);
        if (a != WORLD && slot_by(aTHX_ r, a, '$') >= 0) {
            GV *gv = true_glob(INT2PTR(const SV *, r->atoms[a].a));
            SV *name = sv_newmortal();
            const char *c;
            gv_efullname4(name, gv, "*", TRUE);
            if (gv_fetchsv(name, 0, SVt_PV) == gv) {
                one.type |= LISTED;
                one.set = just(aTHX_ r, atom_of_text(aTHX_ r, name));
            }
            if (!has_atom(r, r->gave_globs, a))
                for (c = SLOTS; *c; c++) {
                    const int var = slot_by(aTHX_ r, a, *c);
                    if (r->vars[var].named || (*c == '&' && GvCV(gv))) {
                        r->gave_globs =
                            both(aTHX_ r, r->gave_globs, just(aTHX_ r, a));
                        r->shared_grew = news(r);
                        break;
                    }
                }
        }
        v = join(aTHX_ r, v, one);
    }
    return v;
}

/* Two names that are one from now on, or were at some time. */
/* The names of a glob that got something, or one that a file brought. If perl
 * may call this code at any time, they may lead there from now on. */
static void
renamed(pTHX_ rhei *r, const state *s, int var)
{
    int i = var;
    if (!r->is_late)
        return;
    do {
        const atom name = r->vars[i].key;
        leaf *l = TAKE(&r->scratch, 1, leaf);
        l->node.key = name;
        /* ABSENT: or it is as it was */
        l->v.set = both(aTHX_ r, name_now(r, s, name), just(aTHX_ r, ABSENT));
        r->atoms[name].renamed = TRUE;
        note_late(aTHX_ r, l);
        i = r->vars[i].twin ? r->vars[i].twin - 1 : var;
    } while (i != var);
}

static void
make_twins(rhei *r, int a, int b)
{
    int i = a, next;
    if (a == b)
        return;
    while (r->vars[i].twin && r->vars[i].twin - 1 != a)
        if ((i = r->vars[i].twin - 1) == b)
            return;
    next = r->vars[a].twin ? r->vars[a].twin : a + 1;
    r->vars[a].twin = r->vars[b].twin ? r->vars[b].twin : b + 1;
    r->vars[b].twin = next;
    r->shared_grew = news(r);
}

/* local *x, or undef *x: a new thing for each name, and no sub. */
static void
empty_globs(pTHX_ rhei *r, state *s, const op_t *o, set_t globs, bool is_local)
{
    U32 i, n;
    atom a;
    EACH (r, globs, i, a)
        for (n = 0; n < 4; n++) {
            const int var = a == WORLD ? -1 : slot_by(aTHX_ r, a, SLOTS[n]);
            const atom new =
                at_op(aTHX_ r, o, kind_of_name(SLOTS[n]), 20 + 4 * i + n);
            set_t to;
            if (var < 0)
                continue;
            if (r->vars[var].perls || var == r->sig_var
                || r->vars[var].gv == PL_envgv) {
                if (r->vars[var].named) {
                    give_up(aTHX_ r, "%s, which gets another name",
                            r->vars[var].name);
                    return;
                }
                continue;
            }
            to = slot_now(aTHX_ r, s, var);
            if (is_local)
                keep_name(aTHX_ r, s, r->vars[var].key);
            if (SLOTS[n] != '&') {
                r->atoms[new].taken = TRUE;
                make(aTHX_ r, s, new);
                if (r->atoms[new].kind == CELL)
                    put_value(aTHX_ r, s, new, of_type(UNSET));
                to = r->sets[globs].n == 1 ? 0 : slot_now(aTHX_ r, s, var);
                to = both(aTHX_ r, to, just(aTHX_ r, new));
            }
            else if (r->sets[globs].n == 1)
                to = just(aTHX_ r, ABSENT);
            else
                to = both(aTHX_ r, to, just(aTHX_ r, ABSENT));
            put_name(aTHX_ r, s, r->vars[var].key, to);
            if (!is_local)
                renamed(aTHX_ r, s, var);
        }
}

/* *x = \$y gives a name another thing, and *x = *y makes one glob of both. */
static items
assign_glob(pTHX_ rhei *r, state *s, op_t *o, value_t v)
{
    const bool is_local = cBOOL(o->private & OPpLVAL_INTRO);
    set_t globs, from, things[4] = {0, 0, 0, 0};
    U32 i, k;
    int n, kinds = 0;
    atom a, b;
    bool sure;
    globs = globs_at(aTHX_ r, s, o);
    if (s->dead || r->gave_up)
        return NOTHING;
    if (is_local && !(o->flags & OPf_SPECIAL))
        empty_globs(aTHX_ r, s, o, globs, TRUE);
    from = globs_of(aTHX_ r, o, limit(aTHX_ r, v, ~(type_t)WILD), FALSE);
    if (r->gave_up)
        return NOTHING;
    if (held_globs(aTHX_ r, s, v).type) {
        give_up(aTHX_ r,
                "a glob that gets a reference to a glob in a variable");
        return NOTHING;
    }
    EACH (r, v.set, i, a) {
        const int kind = r->atoms[a].kind;
        if (kind == FIELDS) {
            give_up(aTHX_ r, "a glob that gets an object of a class");
            return NOTHING;
        }
        if (kind != TEXT && kind != GLOB_) {
            n = kind == CELL ? 0 : kind == ARRAY ? 1 : kind == HASH ? 2 : 3;
            things[n] = both(aTHX_ r, things[n], just(aTHX_ r, a));
        }
    }
    for (n = 0; n < 4; n++) {
        if (v.type & WILD)
            things[n] = both(aTHX_ r, things[n], just(aTHX_ r, WORLD));
        if (things[n])
            kinds++;
        mark_taken(r, things[n]);
    }
    sure = r->sets[globs].n == 1 && !(v.type & (UNDEFS | WILD))
           && kinds + (from ? 1 : 0) == 1;
    EACH (r, globs, i, a)
        for (n = 0; n < 4; n++) {
            const int var = a == WORLD ? -1 : slot_by(aTHX_ r, a, SLOTS[n]);
            set_t to = things[n];
            const char *name;
            if (var < 0) {
                if (kinds) {
                    give_up(aTHX_ r,
                            "a glob without a name that gets something");
                    return NOTHING;
                }
                continue;
            }
            if (!to && !from)
                continue;
            EACH (r, from, k, b) {
                const int other =
                    b == WORLD ? -1 : slot_by(aTHX_ r, b, SLOTS[n]);
                if (other < 0)
                    to = both(aTHX_ r, to, just(aTHX_ r, WORLD));
                else {
                    if (r->vars[other].perls && r->vars[other].named) {
                        give_up(aTHX_ r, "%s, which gets another name",
                                r->vars[other].name);
                        return NOTHING;
                    }
                    to = both(aTHX_ r, to, slot_now(aTHX_ r, s, other));
                    mark_taken(r, to);
                    make_twins(r, var, other);
                }
            }
            name = r->vars[var].name;
            if (r->vars[var].perls || var == r->sig_var
                || r->vars[var].gv == PL_envgv) {
                if (r->vars[var].named || things[n]) {
                    give_up(aTHX_ r, "%s, which gets another name", name);
                    return NOTHING;
                }
                continue;
            }
            if (n == 3 && to != just(aTHX_ r, ABSENT)) {
                const char *own = GvNAME(r->vars[var].gv);
                if (strEQ(own, "DESTROY") || strEQ(own, "AUTOLOAD")
                    || *own == '(') {
                    give_up(aTHX_ r, "%s, which is made when the program runs",
                            name);
                    return NOTHING;
                }
            }
            if (is_local)
                keep_name(aTHX_ r, s, r->vars[var].key);
            put_name(aTHX_ r, s, r->vars[var].key,
                     sure ? to : both(aTHX_ r, slot_now(aTHX_ r, s, var), to));
            if (!is_local)
                renamed(aTHX_ r, s, var);
        }
    may_die(aTHX_ r, s);
    return one_value(aTHX_ r, glob_value(aTHX_ r, globs));
}

/* *x{ARRAY} and the like */
static items
part_of_glob(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *k = o->first;
    set_t globs, texts;
    value_t v = NOTHING_YET;
    U32 i, j;
    atom a, t;
    if (!k || k->type != OP_RV2GV || !k->sibling
        || !known_texts(aTHX_ r,
                        scalar_of(aTHX_ r, s, op(aTHX_ r, s, k->sibling)),
                        &texts)) {
        no_rule(aTHX_ r, o);
        return NOTHING;
    }
    globs = globs_at(aTHX_ r, s, k);
    if (s->dead || r->gave_up)
        return NOTHING;
    EACH (r, texts, i, t) {
        static const struct {
            const char *name;
            char sigil;
        } PARTS[] = {
            {"SCALAR", '$'}, {"ARRAY", '@'}, {"HASH", '%'}, {"CODE", '&'}};
        SV *what = r->atoms[t].text;
        char sigil = 0;
        unsigned n;
        for (n = 0; n < C_ARRAY_LENGTH(PARTS); n++)
            if (text_is(aTHX_ what, PARTS[n].name))
                sigil = PARTS[n].sigil;
        if (text_is(aTHX_ what, "NAME") || text_is(aTHX_ what, "PACKAGE")) {
            v = with_type(aTHX_ r, v, STR);
            continue;
        }
        if (text_is(aTHX_ what, "GLOB")) {
            v = join(aTHX_ r, v, refs_to(aTHX_ r, globs));
            continue;
        }
        if (!sigil) {
            v = with_type(aTHX_ r, v,
                          text_is(aTHX_ what, "IO")
                                  || text_is(aTHX_ what, "FILEHANDLE")
                                  || text_is(aTHX_ what, "FORMAT")
                              ? WILD | UNDEF
                              : UNDEF);
            continue;
        }
        EACH (r, globs, j, a) {
            const int var = a == WORLD ? -1 : slot_by(aTHX_ r, a, sigil);
            set_t to;
            U32 m;
            atom b;
            if (var < 0) {
                v = with_type(aTHX_ r, v, WILD | UNDEF);
                continue;
            }
            if (r->vars[var].perls || var == r->sig_var
                || r->vars[var].gv == PL_envgv) {
                give_up(aTHX_ r, "%s, which gets another name",
                        r->vars[var].name);
                return NOTHING;
            }
            to = slot_now(aTHX_ r, s, var);
            /* sub f; */
            if (sigil == '&' && has_atom(r, to, ABSENT)
                && GvCV(r->vars[var].gv)) {
                give_up(aTHX_ r,
                        "a reference to a sub that is not of this program");
                return NOTHING;
            }
            v = join(aTHX_ r, v, refs_to(aTHX_ r, to));
            EACH (r, to, m, b) /* perl may not have made it yet */
                if (sigil != '$'
                    && (b == ABSENT
                        || (b == r->vars[var].own && !r->vars[var].sv)
                        || (r->atoms[b].how == BY_OP
                            && (INT2PTR(const op_t *, r->atoms[b].a))->type
                                   == OP_RV2GV)))
                    v = with_type(aTHX_ r, v, UNDEF);
        }
    }
    return one_value(aTHX_ r, v);
}

static bool
some_sub(const rhei *r, const char *name)
{
    const sub_t *sub;
    for (sub = r->subs; sub; sub = sub->next)
        if (strEQ(SvPVX(sub->name), name))
            return TRUE;
    return FALSE;
}

static void is_lost(pTHX_ rhei *r, op_t *o, bool is_certain, SV *what);

/* An op follows what this kid gives as a reference. Strings and numbers lead
 * nowhere, but for the names of globs. */
static set_t
followed(pTHX_ rhei *r, state *s, op_t *o, op_t *k, items is, value_t v,
         int kind)
{
    value_t fits;
    set_t to = led_to(aTHX_ r, v, kind, &fits);
    const bool may_name =
        o->type == OP_RV2CV || !(o->private & HINT_STRICT_REFS);
    const bool by_name = v.type & (TEXTS & ~GLOB) && may_name;
    const bool by_ref = kind == CELL || (kind == CODE && o->type == OP_RV2CV);
    U32 i;
    atom a;
    bool is_glob = v.type & (GREF | GLOB);
    /* a blessed one too */
    EACH (r, v.set, i, a)
        if (r->atoms[a].kind == GLOB_)
            is_glob = TRUE;
    k->is_led = k->is_led || (by_ref && is_glob)
                || (kind == CELL && look(r, s, v) & QR_);
    /* (the same for each call, as those before had other things here) */
    takes(k, o, look(r, s, v),
          (KNOWN | UNDEFS | TEXTS)
              & ~(kind_as_type(kind) | GLOB | (by_ref ? GREF : NONE)
                  | (kind == CELL ? QR_ : NONE) | (k->is_led ? OBJ : NONE)
                  | (may_name ? TEXTS : NONE)),
          0);
    /* $$re is the pattern itself */
    if (kind == CELL && look(r, s, v) & QR_) {
        to = both(aTHX_ r, to, just(aTHX_ r, WORLD));
        if (!is_glob && !by_name)
            return to;
    }
    /* a glob has things of each kind, but a reference to one is no reference
     * to them */
    if (is_glob || by_name) {
        const char sigil = kind == CELL    ? '$'
                           : kind == ARRAY ? '@'
                           : kind == HASH  ? '%'
                                           : '&';
        value_t those = limit(
            aTHX_ r, v, ~(type_t)(WILD | (by_name ? NONE : TEXTS & ~GLOB)));
        set_t globs;
        /* ${\*x} is *x, not $x */
        if (kind == CELL)
            EACH (r, v.set, i, a)
                if (r->atoms[a].kind == GLOB_) {
                    if (slot_by(aTHX_ r, a, '$') >= 0) {
                        give_up(aTHX_ r, "*%s, which leads to a variable",
                                GvNAME(INT2PTR(GV *, r->atoms[a].a)));
                        return 0;
                    }
                    to = both(aTHX_ r, to, just(aTHX_ r, WORLD));
                }
        if (kind != CODE || !by_ref)
            EACH (r, v.set, i, a)
                if (r->atoms[a].kind == GLOB_)
                    those.set = without(aTHX_ r, those.set, a);
        globs = globs_of(aTHX_ r, o, those, !by_name);
        if (r->gave_up)
            return 0;
        EACH (r, globs, i, a) {
            const int var = a == WORLD ? -1 : slot_by(aTHX_ r, a, sigil);
            if (var >= 0 && r->vars[var].perls) {
                give_up(aTHX_ r, "%s, which gets another name",
                        r->vars[var].name);
                return 0;
            }
            to = both(aTHX_ r, to,
                      var < 0 ? just(aTHX_ r, WORLD)
                              : slot_now(aTHX_ r, s, var));
        }
        if (kind == CODE && has_atom(r, to, ABSENT) && o->type != OP_RV2CV
            && some_sub(r, "AUTOLOAD")) {
            give_up(
                aTHX_ r,
                "a call of a sub that is not there, which AUTOLOAD may get");
            return 0;
        }
        may_die(aTHX_ r, s);
        if (!to || to == just(aTHX_ r, ABSENT)) {
            if (kind == CODE && to && o->type != OP_ENTERSUB)
                return to;
            if (kind == CODE && to && r->sets[globs].n == 1) {
                const GV *gv =
                    INT2PTR(GV *, r->atoms[r->sets[globs].at[0]].a);
                is_lost(aTHX_ r, o, TRUE,
                        Perl_newSVpvf(aTHX_
                                      "Undefined subroutine &%s::%s called",
                                      HvNAME(GvSTASH(gv)), GvNAME(gv)));
            }
            s->dead = TRUE;
            return 0;
        }
        return to;
    }
    k->texts = both(aTHX_ r, k->texts, texts_only(aTHX_ r, v.set, TRUE));
    /* others too */
    if (v.type & TEXTS && !(v.type & LISTED))
        k->texts =
            both(aTHX_ r, k->texts,
                 both(aTHX_ r, just(aTHX_ r, ABSENT), just(aTHX_ r, WORLD)));
    if (!to || fits.type != v.type || fits.set != v.set)
        may_die(aTHX_ r, s);
    if (!to) {
        s->dead = TRUE;
        return 0;
    }
    /* it came back */
    if (is.last && is.last->kind == ONE
        && (fits.type != v.type || fits.set != v.set))
        know(aTHX_ r, s, is.last, fits);
    return to;
}

/* @$x, %$x and $$x: what the reference leads to. If the op is told to, it
 * makes one where there is none. */
/* Does this make the reference that is missing, in the variable that it gives?
 */
static bool
makes_ref(const op_t *o)
{
    if (!o)
        return FALSE;
    if (o->type == OP_COND_EXPR)
        return o->first && o->first->sibling
               && (makes_ref(o->first->sibling)
                   || makes_ref(o->first->sibling->sibling));
    if (o->type == OP_NULL || o->type == OP_SCOPE || o->type == OP_LEAVE
        || o->type == OP_LINESEQ) {
        const op_t *in = o->first;
        while (in && in->sibling)
            in = in->sibling;
        return makes_ref(in);
    }
    return o->private & OPpDEREF && (is_target(o) || o->type == OP_ENTERSUB);
}

static items
follow_ref(pTHX_ rhei *r, state *s, op_t *o, int kind)
{
    op_t *k = o->first;
    items is, got;
    value_t v;
    set_t to;
    if (!k || k->sibling || o->private & OPpLVAL_INTRO) {
        no_rule(aTHX_ r, o);
        return NOTHING;
    }
    is = op(aTHX_ r, s, k);
    if (s->dead || r->gave_up)
        return NOTHING;
    v = scalar_of(aTHX_ r, s, is);
    if (v.type & UNDEFS && makes_ref(k)) {
        const atom new = at_op(aTHX_ r, o, kind, 0);
        value_t made;
        pin p;
        HOLD(r, p, &is, 1);
        r->atoms[new].taken = TRUE;
        make(aTHX_ r, s, new);
        LET_GO(r, p);
        v = scalar_of(aTHX_ r, s, is);
        made = ref_to(aTHX_ r, new);
        v = join(aTHX_ r, limit(aTHX_ r, v, ~(type_t)UNDEFS), made);
        if (is.last && is.last->kind == ONE && is.last->e.cells) {
            const members m = r->sets[is.last->e.cells];
            write_cells(aTHX_ r, s, is.last->e.cells,
                        m.n != 1 || r->atoms[m.at[0]].many ? made
                        : is.last->e.mixed
                            ? join(aTHX_ r,
                                   contents(aTHX_ r, s, is.last->e.cells),
                                   made)
                            : v);
            if (is.last->path)
                know(aTHX_ r, s, is.last, v);
        }
    }
    else if (v.type & UNDEFS && !(o->private & HINT_STRICT_REFS)) {
        give_up(aTHX_ r, "undef as a reference where strict refs is off");
        return NOTHING;
    }
    to = followed(aTHX_ r, s, o, k, is, v, kind);
    if (s->dead || r->gave_up)
        return NOTHING;
    got = cells_at(aTHX_ r, to, 0, 0);
    if (is.last && is.last->kind == ONE && is.last->path) {
        got.first->path =
            atom_by(aTHX_ r, BY_PART, NAME, is.last->path, THE_REST - kind);
        got.first->via = is.last->needs;
        got.first->needs = both(aTHX_ r, got.first->needs, is.last->needs);
    }
    return got;
}

/* A reference to each thing. */
static items
make_refs(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *k = o->first;
    items is = NOTHING, got = NOTHING;
    list_t *l;
    U32 i;
    pin p;
    if (k && k->type == OP_NULL && k->was == OP_LIST)
        k = k->first;
    if (k && k->type == OP_PUSHMARK)
        k = k->sibling;
    if (k && !k->sibling && k->type == OP_RV2GV) { /* \*STDOUT */
        const set_t globs = globs_at(aTHX_ r, s, k);
        atom a;
        if (s->dead || r->gave_up)
            return NOTHING;
        if (k->private & OPpLVAL_INTRO)
            empty_globs(aTHX_ r, s, k, globs, TRUE);
        EACH (r, globs, i, a)
            if (a != WORLD && !leaf_at(r, s, a))
                make(aTHX_ r, s, a);
        return one_value(aTHX_ r, refs_to(aTHX_ r, globs));
    }
    for (; k; k = k->sibling) {
        const bool is_whole = is_holder(k) && k->flags & OPf_REF;
        HOLD(r, p, &got, 1);
        is = is_whole ? holders(aTHX_ r, s, k) : op(aTHX_ r, s, k);
        LET_GO(r, p);
        if (s->dead || r->gave_up)
            return NOTHING;
        if (is_whole) {
            append(&got,
                   one_value(aTHX_ r, refs_to(aTHX_ r, is.first->e.cells)));
            continue;
        }
        if (k->type == OP_RV2CV) {
            append(&got, is);
            continue;
        }
        if (!is.first)
            continue;
        l = list_of(aTHX_ r, is);
        is = a_list(aTHX_ r, list_join(aTHX_ r, l, l));
        HOLD(r, p, &is, 1);
        for (i = 0; i < is.first->list->n + 2; i++) {
            const bool is_rest = i >= is.first->list->n;
            entry *e = is_rest ? &is.first->list->rest[i - is.first->list->n]
                               : &is.first->list->at[i];
            if (e->cells || e->v.type) {
                set_t cells = made_now(
                    aTHX_ r, s, alias_of(aTHX_ r, s, e, k, 8 + i, is_rest));
                value_t v;
                /* a new undef, for what delete did not find */
                if (has_atom(r, cells, ABSENT)) {
                    const atom new =
                        make(aTHX_ r, s, at_op(aTHX_ r, o, CELL, 8 + i));
                    put_value(aTHX_ r, s, new, of_type(UNSET));
                    cells = both(aTHX_ r, cells, just(aTHX_ r, new));
                }
                v = refs_to(aTHX_ r, cells);
                /* (it may be a new one) */
                l = is.first->list;
                *(is_rest ? &l->rest[i - l->n] : &l->at[i]) = entry_of(v);
            }
        }
        LET_GO(r, p);
        l = is.first->list;
        append(&got, l->n == 1 && l->always == 1 && !l->more
                         ? one_value(aTHX_ r, l->at[0].v)
                         : is);
    }
    return got;
}

/* The members that the walk has not met yet join the pile. Many cells have the
 * same set. */
static void
walk_to(pTHX_ rhei *r, pile *all, set_t set)
{
    U32 i;
    atom a;
    if (!first_walk(r, set))
        return;
    r->work += r->sets[set].n;
    EACH (r, set, i, a) {
        if (a == WORLD || a == ABSENT || r->atoms[a].kind == TEXT)
            continue;
        if (a >= r->seen_size) {
            const U32 size = r->natoms * 2;
            Renew(r->seen, size, U32);
            Zero(r->seen + r->seen_size, size - r->seen_size, U32);
            r->seen_size = size;
        }
        if (r->seen[a] == r->epoch)
            continue;
        r->seen[a] = r->epoch;
        pile_on(aTHX_ all, &a, 1);
    }
}

/* All that these lead to, and what that leads to, and so on. */
static set_t
reached(pTHX_ rhei *r, const state *s, set_t from)
{
    U32 i, k;
    pile all;
    r->epoch++;
    pile_start(&all);
    walk_to(aTHX_ r, &all, from);
    for (i = 0; i < all.n; i++) {
        const atom a = all.at[i];
        const leaf *l = leaf_at(r, s, a);
        if (r->atoms[a].kind == GLOB_) {
            const char *c;
            for (c = SLOTS; *c; c++)
                if (slot_by(aTHX_ r, a, *c) >= 0)
                    walk_to(aTHX_ r, &all,
                            name_now(r, s,
                                     r->vars[slot_by(aTHX_ r, a, *c)].key));
        }
        /* its name stands for it */
        if (l && r->atoms[a].kind == CELL && l->v.type & GLOB) {
            const set_t texts = l->v.set;
            atom t;
            EACH (r, texts, k, t)
                if (r->atoms[t].kind == TEXT
                    && SvPV_nolen(r->atoms[t].text)[0] == '*') {
                    const atom glob = glob_atom(
                        aTHX_ r, gv_fetchsv(r->atoms[t].text, 0, SVt_PV));
                    if (glob)
                        walk_to(aTHX_ r, &all, just(aTHX_ r, glob));
                }
        }
        if (!l)
            continue;
        walk_to(aTHX_ r, &all, content(aTHX_ r, s, a).set);
        if (l->shape) {
            for (k = 0; k < l->shape->n; k++)
                walk_to(aTHX_ r, &all, l->shape->at[k].cells);
            walk_to(aTHX_ r, &all, l->shape->rest);
        }
        if (r->atoms[a].kind == CODE) {
            const sub_t *sub = r->sub_at[r->atoms[a].b];
            for (k = 0; k < (U32)sub->nsees; k++)
                walk_to(aTHX_ r, &all,
                        name_now(r, s, atom_by(aTHX_ r, BY_PART, NAME, a,
                                            sub->sees[k])));
        }
    }
    return pile_done(aTHX_ r, &all);
}

static set_t methods_of_all(pTHX_ rhei *r, state *s, set_t things);
static void lose_inner(pTHX_ rhei *r, state *s, const sub_t *sub);
static bool is_shared_now(const rhei *r, const sub_t *sub);
static items call_shared(pTHX_ rhei *r, state *s, sub_t *sub, int want);

#define MOST_APART 8 /* so many subs that one call may be of have an @_ each */

/* The state of a call that code nobody can read makes, or may make. */
static void
call_for_any(pTHX_ rhei *r, state **s, atom a, value_t any, const op_t *o,
             bool is_crowd)
{
    state *turn = copy_state(aTHX_ r, *s);
    const items given = any_number(aTHX_ r, entry_of(any));
    r->share = TRUE;
    r->is_crowd = is_crowd;
    call_sub(aTHX_ r, turn, a, &given, o, G_LIST);
    meet(aTHX_ r, s, turn);
}

/* Code that nobody can read runs. It may write all that it was given, and what
 * that leads to, and it may keep it. It may call the subs that are there. */
static items
run_unseen(pTHX_ rhei *r, state *s, const op_t *o)
{
    set_t all = reached(aTHX_ r, s, content(aTHX_ r, s, WORLD).set);
    value_t any;
    U32 i;
    atom a;
    bool grew, is_crowd;
    frame f;
    set_t methods;
    pile cells;
    any.type = ANY | (all ? REF_ : NONE);
    any.set = all;
    put_value(aTHX_ r, s, WORLD,
              join(aTHX_ r, content(aTHX_ r, s, WORLD), any));
    methods = methods_of_all(aTHX_ r, s, all);
    is_crowd = r->sets[methods].n > MOST_APART;
    mark_taken(r, all);
    pile_start(&cells);
    a = WORLD; /* (so a write adds) */
    pile_on(aTHX_ &cells, &a, 1);
    EACH (r, all, i, a) {
        if (r->atoms[a].kind == CELL)
            pile_on(aTHX_ &cells, &a, 1);
        else if (r->atoms[a].kind == ARRAY || r->atoms[a].kind == HASH) {
            lose_any(aTHX_ r, s, a);
            put_part(aTHX_ r, s, a, THE_REST, just(aTHX_ r, WORLD));
        }
        else if (r->atoms[a].kind
                 == GLOB_) { /* and it may give its names other things */
            const char *c;
            for (c = SLOTS; *c; c++) {
                const int var = slot_by(aTHX_ r, a, *c);
                if (var >= 0 && !r->vars[var].perls) {
                    put_name(aTHX_ r, s, r->vars[var].key,
                             both(aTHX_ r, slot_now(aTHX_ r, s, var),
                                  just(aTHX_ r, WORLD)));
                    renamed(aTHX_ r, s, var);
                }
            }
        }
    }
    write_cells(aTHX_ r, s, pile_done(aTHX_ r, &cells), any);
    /* it may catch what they die of */
    Zero(&f, 1, frame);
    f.kind = EVAL;
    f.up = r->frame;
    f.depth = DEPTH(s);
    r->frame = &f;
    r->catching++;
    do {
        state *before = copy_state(aTHX_ r, s);
        grew = FALSE;
        EACH (r, all, i, a)
            if (r->atoms[a].kind == CODE && !r->gave_up)
                call_for_any(aTHX_ r, &s, a, any, o, is_crowd);
        EACH (r, methods, i, a)
            if (!r->gave_up)
                call_for_any(aTHX_ r, &s, a, any, o, is_crowd);
        meet(aTHX_ r, &s, f.dies);
        grew = meet_again(aTHX_ r, &before, s);
    } while (grew && !r->gave_up);
    r->catching--;
    r->frame = f.up;
    may_die(aTHX_ r, s);
    return NOTHING;
}

/* What has no class yet may get one that nobody knows. */
static void
may_be_blessed(pTHX_ rhei *r, state *s, set_t things)
{
    U32 i;
    atom a;
    const bool is_first = !r->edits;
    if (is_first)
        edit_map(aTHX_ r);
    EACH (r, things, i, a) {
        const leaf *l = r->atoms[a].kind == TEXT ? NULL : leaf_at(r, s, a);
        if (l && a != WORLD && r->atoms[a].kind != FIELDS
            && (!l->classes || has_atom(r, l->classes, ABSENT))
            && !has_atom(r, l->classes, r->some_class)) {
            leaf *new = new_leaf(aTHX_ r, s, a);
            new->classes = both(
                aTHX_ r, l->classes ? l->classes : just(aTHX_ r, ABSENT),
                just(aTHX_ r, r->some_class));
            put(aTHX_ r, s, new);
        }
    }
    if (is_first)
        r->edits = NULL;
}

/* It is called with these arguments. As for a sub that is called often, there
 * is one reading for all its calls after a while: most bring nothing new. */
static items
unseen(pTHX_ rhei *r, state *s, items args, const op_t *o, int want)
{
    const list_t *l = list_of(aTHX_ r, args);
    sub_t *const sub = r->unseen;
    value_t any;
    U32 i;
    any.set = 0;
    /* it may bless what it is given */
    for (i = 0; i < l->n + 2; i++) {
        const entry *e = i < l->n ? &l->at[i] : &l->rest[i - l->n];
        may_be_blessed(aTHX_ r, s, read_entry(aTHX_ r, s, e).set);
    }
    for (i = 0; i < l->n + 2; i++) {
        const entry *e = i < l->n ? &l->at[i] : &l->rest[i - l->n];
        any.set = both(
            aTHX_ r, any.set,
            both(aTHX_ r, e->cells,
                 texts_only(aTHX_ r, read_entry(aTHX_ r, s, e).set, FALSE)));
    }
    any.type = ANY | (any.set ? REF_ : NONE);
    put_value(aTHX_ r, s, WORLD,
              join(aTHX_ r, content(aTHX_ r, s, WORLD), any));
    if (is_shared_now(r, sub)) {
        const knowledge known = known_now(r, s);
        op_t *const caller = r->caller;
        if (r->enters)
            r->enters[sub->index] = TRUE;
        r->places = r->share = FALSE;
        r->caller = NULL;
        (void)call_shared(aTHX_ r, s, sub, G_VOID);
        r->caller = caller;
        if (!s->dead)
            known_still(aTHX_ r, s, &known);
    }
    else {
        sub->times++;
        (void)run_unseen(aTHX_ r, s, o);
    }
    lose_inner(aTHX_ r, s, NULL);
    if (want == G_VOID || s->dead || r->gave_up)
        return NOTHING;
    any = content(aTHX_ r, s, WORLD);
    return want == G_LIST ? any_number(aTHX_ r, entry_of(any))
                          : one_value(aTHX_ r, any);
}

static items
match_var(pTHX_ rhei *r, U32 which)
{
    const atom cell = atom_by(aTHX_ r, BY_MATCH, CELL, 0, which);
    r->atoms[cell].fixed = r->atoms[cell].taken = TRUE;
    return cells_at(aTHX_ r, just(aTHX_ r, cell), cell,
                    just(aTHX_ r, MATCHED));
}

/* $1, $& and so on. */
static bool
names_match(const char *name, U32 *which)
{
    if (name[0] != '$')
        return FALSE;
    name++;
    *which = 0;
    if (*name >= '1' && *name <= '9') {
        *which = (U32)atoi(name);
        return *which < ANY_GROUP;
    }
    if (strEQ(name, "&") || strEQ(name, "`") || strEQ(name, "'"))
        return TRUE;
    if (strEQ(name, "+") || strEQ(name, "^N")) {
        *which = LAST_GROUP;
        return TRUE;
    }
    return FALSE;
}

/* %+, %-, @+, @- and @{^CAPTURE}, as op reads them. */
static const char *
match_holder(const rhei *r, const op_t *o)
{
    const char *name =
        o && o->var >= 0 && r->vars[o->var].perls ? r->vars[o->var].name : "";
    return strEQ(name, "%+") || strEQ(name, "%-") || strEQ(name, "@+")
                   || strEQ(name, "@-") || strEQ(name, "@^CAPTURE")
               ? name
               : NULL;
}

/* A part of one. */
static items
match_part(pTHX_ rhei *r, const char *name, value_t key)
{
    set_t texts;
    const bool is_one =
        known_texts(aTHX_ r, key, &texts) && r->sets[texts].n == 1;
    const atom text = is_one ? r->sets[texts].at[0] : 0;
    if (strEQ(name, "%+"))
        return match_var(aTHX_ r, is_one ? NAMED | text : ANY_GROUP);
    if (strEQ(name, "%-"))
        return value(aTHX_ r, WILD | UNDEF);
    if (name[1] != '^')
        return value(aTHX_ r, INT | UNDEF);
    if (is_one && looks_like_number(r->atoms[text].text)
        && SvNV(r->atoms[text].text) >= 0 && SvNV(r->atoms[text].text) < 1000)
        return match_var(aTHX_ r, (U32)SvIV(r->atoms[text].text) + 1);
    return match_var(aTHX_ r, ANY_GROUP);
}

/* All of one. */
static items
match_parts(pTHX_ rhei *r, const char *name, int want)
{
    list_t *l;
    if (want != G_LIST)
        return value(aTHX_ r, INT);
    if (name[0] == '@')
        return any_number(
            aTHX_ r,
            entry_of(of_type(name[1] == '^' ? STR | UNDEF : INT | UNDEF)));
    l = new_list(aTHX_ r);
    l->more = TRUE;
    l->parity = 1;
    l->rest[0] = entry_of(of_type(STR));
    l->rest[1] = entry_of(of_type(name[1] == '+' ? STR : WILD));
    return a_list(aTHX_ r, l);
}

static items
variable(pTHX_ rhei *r, state *s, const op_t *o)
{
    set_t cells;
    U32 which;
    if (o->var < 0)
        return follow_ref(aTHX_ r, s, (op_t *)o, CELL);
    if (r->vars[o->var].perls && names_match(r->vars[o->var].name, &which)
        && !(o->private & OPpLVAL_INTRO))
        return match_var(aTHX_ r, which);
    cells = things_of(aTHX_ r, s, o);
    if (r->vars[o->var].perls) {
        static const struct {
            const char *name;
            type_t type;
        } PLAIN_ONES[] = {
            {"$0", STR},       {"$$", INT},  {"$!", DUAL | STR | FALSE_},
            {"$^O", STR},      {"$^X", STR}, {"$^T", INT},
            {"$<", INT},       {"$>", INT},  {"$(", STR | INT},
            {"$)", STR | INT}, {"$?", INT},  {"$.", INT | STR | UNDEF}};
        unsigned i;
        if (o->private & OPpLVAL_INTRO && !may_write(r->vars[o->var].name)) {
            give_up(aTHX_ r, "local %s", r->vars[o->var].name);
            return NOTHING;
        }
        for (i = 0; i < C_ARRAY_LENGTH(PLAIN_ONES); i++)
            if (strEQ(r->vars[o->var].name, PLAIN_ONES[i].name)
                && !(o->private & OPpLVAL_INTRO))
                return value(aTHX_ r, PLAIN_ONES[i].type);
        return cells_at(aTHX_ r, just(aTHX_ r, WORLD), 0, 0);
    }
    return cells_at(aTHX_ r, cells, r->vars[o->var].key,
                    just(aTHX_ r, r->vars[o->var].key));
}

/* The arrays or hashes that an op names: one item with them in place of cells.
 */
static items
holders(pTHX_ rhei *r, state *s, op_t *o)
{
    set_t to;
    if (o->var < 0)
        return follow_ref(aTHX_ r, s, o, is_hash(o) ? HASH : ARRAY);
    if (r->vars[o->var].perls) {
        give_up(aTHX_ r, "no rule for %s", r->vars[o->var].name);
        return NOTHING;
    }
    to = things_of(aTHX_ r, s, o);
    if (r->sets[to].n && r->atoms[r->sets[to].at[0]].is_stash) {
        give_up(aTHX_ r, "a use of the names of a package");
        return NOTHING;
    }
    return cells_at(aTHX_ r, to, r->vars[o->var].key,
                    just(aTHX_ r, r->vars[o->var].key));
}

static bool
is_holder(const op_t *o)
{
    return o->type == OP_PADAV || o->type == OP_PADHV || o->type == OP_RV2AV
           || o->type == OP_RV2HV;
}

static bool
is_hash(const op_t *o)
{
    return o->type == OP_PADHV || o->type == OP_RV2HV;
}

/* How many there are in it. */
static value_t
count_of(pTHX_ rhei *r, const state *s, set_t in)
{
    value_t v = NOTHING_YET;
    U32 i;
    atom a;
    EACH (r, in, i, a) {
        bool exact;
        U32 n;
        if (r->atoms[a].kind == HASH) {
            const shape *h = parts(r, s, a);
            exact = !h->rest && !r->atoms[a].many;
            for (n = 0; n < h->n; n++)
                if (has_atom(r, h->at[n].cells, ABSENT))
                    exact = FALSE;
        }
        else
            n = least_of(r, s, a, &exact);
        v = join(aTHX_ r, v, exact ? number_value(aTHX_ r, n) : of_type(INT));
    }
    return v;
}

/* All elements, one after another. */
static list_t *
elements(pTHX_ rhei *r, const state *s, atom array)
{
    list_t *l = new_list(aTHX_ r);
    const shape *h = parts(r, s, array);
    bool exact;
    const U32 least = least_of(r, s, array, &exact);
    U32 i;
    if (array == WORLD) {
        l->more = TRUE;
        l->parity = 3;
        l->rest[0] = l->rest[1] = entry_at(just(aTHX_ r, WORLD));
        return l;
    }
    l->n = h->n < MOST_LIST ? h->n : MOST_LIST;
    l->always = least < l->n ? least : l->n;
    for (i = 0; i < h->n; i++) {
        const entry e = entry_at(without(aTHX_ r, h->at[i].cells, ABSENT));
        if (i < l->n)
            l->at[i] = e;
        else {
            place(aTHX_ r, l, &e, l->n, 3);
        }
    }
    if (h->rest) {
        const entry e = entry_at(h->rest);
        place(aTHX_ r, l, &e, l->n, 3);
    }
    l->parity = exact ? 1 << (h->n & 1) : 3;
    return l;
}

static items
elements_of(pTHX_ rhei *r, const state *s, set_t arrays)
{
    list_t *all = NULL;
    U32 i;
    atom a;
    EACH (r, arrays, i, a) {
        list_t *l = elements(aTHX_ r, s, a);
        all = all ? list_join(aTHX_ r, all, l) : l;
    }
    return all && (all->n || all->more) ? a_list(aTHX_ r, all) : NOTHING;
}

static items
pairs_of(pTHX_ rhei *r, const state *s, set_t hashes)
{
    items is = NOTHING;
    const shape *all = NULL;
    U32 i;
    atom h;
    EACH (r, hashes, i, h) {
        if (h == WORLD)
            return a_list(aTHX_ r, elements(aTHX_ r, s, WORLD));
        all = all ? meet_hashes(aTHX_ r, all, parts(r, s, h)) : parts(r, s, h);
    }
    if (all && (all->n || all->rest)) {
        item *it = add_item(aTHX_ r, &is);
        it->kind = PAIRS;
        it->pairs = all;
    }
    return is;
}

/* An array or a hash as a value: a list, or how many. */
static items
whole(pTHX_ rhei *r, state *s, op_t *o)
{
    const int want = want_of(r, o);
    items is;
    if (match_holder(r, o) && !(o->flags & OPf_REF))
        return match_parts(aTHX_ r, match_holder(r, o), want);
    is = holders(aTHX_ r, s, o);
    if (s->dead || r->gave_up || !is.first)
        return NOTHING;
    if (o->flags & OPf_REF)
        return is;
    if (want != G_LIST)
        return one_value(aTHX_ r, count_of(aTHX_ r, s, is.first->e.cells));
    return is_hash(o) ? pairs_of(aTHX_ r, s, is.first->e.cells)
                      : elements_of(aTHX_ r, s, is.first->e.cells);
}

/* -- elements */

/* The cells of an element with this index or key. `lval`: it is there
 * afterwards. */
static items
element(pTHX_ rhei *r, state *s, const item *in, value_t index, bool lval)
{
    const set_t from = in->e.cells;
    set_t texts, cells = 0;
    const bool known = known_texts(aTHX_ r, index, &texts);
    U32 i, k;
    atom h, t;
    items is;
    const bool one = r->sets[from].n == 1;
    atom part = THE_REST;
    EACH (r, from, i, h) {
        if (h == ABSENT)
            continue;
        if (!known) {
            if (lval)
                cells = both(aTHX_ r, cells,
                             vivify_part(aTHX_ r, s, h, THE_REST, FALSE));
            else
                cells = both(aTHX_ r, cells,
                             maybe_not(aTHX_ r, cells_in(aTHX_ r, s, h)));
            continue;
        }
        EACH (r, texts, k, t) {
            const bool sure = one && r->sets[texts].n == 1;
            part = t;
            if (h != WORLD && r->atoms[h].kind == ARRAY) {
                const IV n = SvIV(sv_mortalcopy(r->atoms[t].text));
                bool exact;
                const U32 least = least_of(r, s, h, &exact);
                part = n >= 0 && n < (IV)THE_REST ? (atom)n
                       : exact && -n <= (IV)least ? (atom)(least + n)
                                                  : THE_REST;
                /* before the first: nothing, and no place to write */
                if (n < 0 && exact && -n > (IV)least) {
                    if (!lval)
                        cells = maybe_not(aTHX_ r, cells);
                    continue;
                }
                /* the last, wherever that is */
                if (n == -1 && !exact && least) {
                    const shape *all = parts(r, s, h);
                    U32 j;
                    for (j = least - 1; j < all->n; j++)
                        cells =
                            both(aTHX_ r, cells,
                                 without(aTHX_ r, all->at[j].cells, ABSENT));
                    cells = both(aTHX_ r, cells, all->rest);
                    continue;
                }
            }
            if (lval)
                cells = both(aTHX_ r, cells,
                             vivify_part(aTHX_ r, s, h, part, sure));
            else
                cells = both(aTHX_ r, cells,
                             part == THE_REST
                                 ? maybe_not(aTHX_ r, cells_in(aTHX_ r, s, h))
                                 : cells_of_part(aTHX_ r, s, h, part));
        }
    }
    is = cells_at(aTHX_ r, cells, 0, in->needs);
    if (known && r->sets[texts].n == 1) {
        if (in->path)
            is.first->path = atom_by(aTHX_ r, BY_PART, NAME, in->path,
                                     r->sets[texts].at[0]);
        if (one && part != THE_REST) {
            is.first->holder = r->sets[from].at[0];
            is.first->part = part;
        }
    }
    return is;
}

static value_t
index_of(pTHX_ rhei *r, state *s, op_t *kid, const op_t *taker, items is,
         bool of_hash)
{
    const value_t v = taken(aTHX_ r, s, kid, taker, is,
                            of_hash ? NOT_A_STRING : NOT_A_NUMBER,
                            of_hash ? MAYBE_STRING : MAYBE_NUMBER);
    if (!of_hash)
        converted(aTHX_ r, s, is);
    return v;
}

/* Any part of it may be gone. */
static void
lose_any(pTHX_ rhei *r, state *s, atom h)
{
    const shape *was = parts(r, s, h);
    shape *to = new_shape(aTHX_ r, was->n);
    U32 i;
    for (i = 0; i < was->n; i++) {
        to->at[i] = was->at[i];
        to->at[i].cells = maybe_not(aTHX_ r, was->at[i].cells);
    }
    to->rest = was->rest;
    put_shape(aTHX_ r, s, h, to);
    /* or a gap */
    if (r->atoms[h].kind == ARRAY)
        vivify_part(aTHX_ r, s, h, THE_REST, FALSE);
}

/* local $h{x}: number `which` of those that the op makes. */
static items
local_element(pTHX_ rhei *r, state *s, const op_t *o, const item *in,
              value_t index, U32 which)
{
    items got = element(aTHX_ r, s, in, index, FALSE);
    U32 i, k;
    atom h, t, new;
    set_t texts;
    bool more = FALSE, from_end = FALSE;
    /* perl counts from the end again when it puts it back */
    if (known_texts(aTHX_ r, index, &texts))
        EACH (r, texts, i, t)
            if (*SvPV_nolen(r->atoms[t].text) == '-')
                from_end = TRUE;
    if (got.first->holder && !r->atoms[got.first->holder].many
        && !(from_end && r->atoms[got.first->holder].kind == ARRAY)) {
        undo *u = open_undo(aTHX_ r, s);
        new = at_op(aTHX_ r, o, CELL, which);
        u->by = o;
        u->holder = got.first->holder;
        u->part = got.first->part;
        u->was = got.first->e.cells;
        mark_taken(r, u->was);
        /* those before it */
        if (r->atoms[u->holder].kind == ARRAY && has_atom(r, u->was, ABSENT))
            vivify_part(aTHX_ r, s, u->holder, u->part, FALSE);
        r->atoms[new].taken = TRUE;
        make(aTHX_ r, s, new);
        put_value(aTHX_ r, s, new, of_type(UNSET));
        put_part(aTHX_ r, s, u->holder, u->part, just(aTHX_ r, new));
        return element(aTHX_ r, s, in, index, FALSE);
    }
    if (!element(aTHX_ r, s, in, index, TRUE).first->e.cells) {
        s->dead = TRUE;
        return NOTHING;
    }
    /* from now on each that it can be may be this one, and later the old one
     * again */
    new = at_op(aTHX_ r, o, CELL, LOCAL_ANY);
    r->atoms[new].taken = now_many(r, new);
    make(aTHX_ r, s, new);
    put_value(aTHX_ r, s, new,
              with_type(aTHX_ r, content(aTHX_ r, s, new), UNSET));
    EACH (r, in->e.cells, i, h) {
        const shape *was = h == WORLD || h == ABSENT ? NULL : parts(r, s, h);
        const bool known = was && r->atoms[h].kind == HASH
                           && known_texts(aTHX_ r, index, &texts);
        if (!was)
            continue;
        for (k = 0; k <= (known ? r->sets[texts].n - 1 : was->n); k++) {
            undo *u = open_undo(aTHX_ r, s);
            t = known        ? r->sets[texts].at[k]
                : k < was->n ? was->at[k].part
                             : THE_REST;
            u->by = o;
            u->more = more;
            u->depth -= more;
            more = TRUE;
            u->holder = h;
            u->part = t;
            u->was =
                t == THE_REST ? was->rest : cells_of_part(aTHX_ r, s, h, t);
            u->maybe = TRUE;
            mark_taken(r, u->was);
            put_part(aTHX_ r, s, h, t,
                     both(aTHX_ r, u->was, just(aTHX_ r, new)));
        }
        lose_any(aTHX_ r, s, h);
    }
    got =
        cells_at(aTHX_ r,
                 has_atom(r, in->e.cells, WORLD)
                     ? both(aTHX_ r, just(aTHX_ r, new), just(aTHX_ r, WORLD))
                     : just(aTHX_ r, new),
                 0, 0);
    return got;
}

/* The caller may write to what this sub gives. */
static bool
gives_places(const rhei *r)
{
    const frame *f = r->frame;
    while (f && f->kind != SUB)
        f = f->up;
    return f && f->places;
}

/* aelem and helem: the container, and then the index or key. */
static items
elem(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *a = o->first, *b = a ? a->sibling : NULL;
    items is[2], got;
    pin p;
    value_t index;
    const bool lval = (o->flags & OPf_MOD && !(o->private & OPpLVAL_DEFER))
                      || (o->private & OPpMAYBE_LVSUB && gives_places(r));
    if (!b || !is_holder(a)) {
        no_rule(aTHX_ r, o);
        return NOTHING;
    }
    if (match_holder(r, a) && !(o->private & OPpLVAL_INTRO)) {
        is[1] = op(aTHX_ r, s, b);
        return s->dead
                   ? NOTHING
                   : match_part(aTHX_ r, match_holder(r, a),
                                index_of(aTHX_ r, s, b, o, is[1], is_hash(a)));
    }
    is[0] = holders(aTHX_ r, s, a);
    HOLD(r, p, is, 1);
    is[1] = op(aTHX_ r, s, b);
    LET_GO(r, p);
    if (s->dead || r->gave_up)
        return NOTHING;
    index = index_of(aTHX_ r, s, b, o, is[1], is_hash(a));
    if (o->private & OPpLVAL_INTRO)
        return local_element(aTHX_ r, s, o, is[0].first, index, 0);
    got = element(aTHX_ r, s, is[0].first, index, lval);
    if (is[0].first->path && is[1].first && is[1].first == is[1].last
        && is[1].first->path && !is[1].first->e.fixed) {
        item by_name = *got.first;
        by_name.path = atom_by(aTHX_ r, BY_PART, NAME, is[0].first->path,
                               is[1].first->path);
        /* $h{$k}, whatever $k has */
        if (!got.first->path || fact_of(aTHX_ r, s, &by_name))
            got.first->path = atom_by(aTHX_ r, BY_PART, NAME,
                                      is[0].first->path, is[1].first->path);
        got.first->needs = both(aTHX_ r, got.first->needs, is[1].first->needs);
        got.first->via = both(aTHX_ r, got.first->via, is[1].first->needs);
    }
    /* perl dies: it is before the first */
    if (lval && !got.first->e.cells) {
        s->dead = TRUE;
        return NOTHING;
    }
    /* an argument, which is there once it is written to */
    if (o->flags & OPf_MOD && !lval
        && has_atom(r, got.first->e.cells, ABSENT)) {
        U32 i;
        atom h;
        const fact *f = fact_of(aTHX_ r, s, got.first);
        got.first->e.cells = without(aTHX_ r, got.first->e.cells, ABSENT);
        if (f && !(f->v.type & UNDEFS)) {
            got.first->e.v = f->v;
            got.first->e.fixed = TRUE;
            got.first->path = 0;
            return got;
        }
        EACH (r, is[0].first->e.cells, i, h)
            if (h != WORLD && h != ABSENT) {
                const atom later =
                    atom_by(aTHX_ r, BY_WRITE, CELL, h,
                            got.first->holder ? got.first->part : THE_REST);
                make(aTHX_ r, s, later);
                r->atoms[h].deferred = TRUE;
                got.first->e.cells =
                    both(aTHX_ r, got.first->e.cells, just(aTHX_ r, later));
            }
        got.first->path = 0;
    }
    return got;
}

/* A slice, or one with its keys: the list of keys, and then the container. */
static items
slice(pTHX_ rhei *r, state *s, op_t *o, bool with_keys)
{
    op_t *a = o->first ? o->first->sibling : NULL, *b = a ? a->sibling : NULL;
    items is[2], got = NOTHING;
    pin p;
    list_t *l;
    U32 i;
    const bool lval =
        o->flags & OPf_MOD || (o->private & OPpMAYBE_LVSUB && gives_places(r));
    if (!b || !is_holder(b) || (o->private & OPpLVAL_INTRO && with_keys)) {
        no_rule(aTHX_ r, o);
        return NOTHING;
    }
    is[0] = op(aTHX_ r, s, a);
    if (match_holder(r, b) && !with_keys && want_of(r, o) == G_LIST) {
        if (s->dead)
            return NOTHING;
        l = read_list(aTHX_ r, s, is[0]);
        takes(a, o, of_list(aTHX_ r, s, l) | MAYBE_NONE(l),
              is_hash(b) ? NOT_A_STRING : NOT_A_NUMBER,
              is_hash(b) ? MAYBE_STRING : MAYBE_NUMBER);
        for (i = 0; i < l->always; i++)
            append(&got, match_part(aTHX_ r, match_holder(r, b), l->at[i].v));
        if (l->always < l->n || l->more)
            append(&got, any_number(aTHX_ r, entry_of(of_type(ANY))));
        return got;
    }
    HOLD(r, p, is, 1);
    is[1] = holders(aTHX_ r, s, b);
    LET_GO(r, p);
    if (s->dead || r->gave_up)
        return NOTHING;
    l = read_list(aTHX_ r, s, is[0]);
    if (!is_hash(b))
        all_converted(aTHX_ r, s, is[0]);
    takes(a, o, of_list(aTHX_ r, s, l) | MAYBE_NONE(l),
          is_hash(b) ? NOT_A_STRING : NOT_A_NUMBER,
          is_hash(b) ? MAYBE_STRING : MAYBE_NUMBER);
    if (o->private & OPpLVAL_INTRO) { /* local @h{...} */
        for (i = 0; i < l->always && !s->dead; i++)
            append(&got,
                   local_element(aTHX_ r, s, o, is[1].first, l->at[i].v, i));
        if (!s->dead && (l->always < l->n || l->more)) {
            list_t *more = new_list(aTHX_ r);
            more->more = TRUE;
            more->parity = 3;
            more->rest[0] = more->rest[1] = entry_at(
                local_element(aTHX_ r, s, o, is[1].first, of_type(STR), 0)
                    .first->e.cells);
            append(&got, a_list(aTHX_ r, more));
        }
        return s->dead ? NOTHING : got;
    }
    for (i = 0; i < l->always; i++) {
        if (with_keys)
            append(&got, one_value(aTHX_ r, l->at[i].v));
        append(&got, element(aTHX_ r, s, is[1].first, l->at[i].v, lval));
    }
    if (l->always < l->n || l->more) {
        list_t *more = new_list(aTHX_ r);
        entry e;
        U32 k;
        more->more = TRUE;
        for (k = l->always; k < l->n + 2; k++) {
            const entry key = k < l->n ? l->at[k] : l->rest[k - l->n];
            if (!key.v.type)
                continue;
            e = entry_at(
                element(aTHX_ r, s, is[1].first, key.v, lval).first->e.cells);
            if (with_keys) {
                more->rest[0] = join_entries(aTHX_ r, &more->rest[0], &key);
                more->rest[1] = join_entries(aTHX_ r, &more->rest[1], &e);
            }
            else {
                more->rest[0] = join_entries(aTHX_ r, &more->rest[0], &e);
                more->rest[1] = more->rest[0];
                more->parity = 3;
            }
        }
        append(&got, a_list(aTHX_ r, more));
    }
    if (want_of(r, o) == G_SCALAR && got.last) { /* its last one */
        items last = NOTHING;
        if (got.last->kind == ONE) {
            *add_item(aTHX_ r, &last) = *got.last;
            return last;
        }
        return one_value(aTHX_ r, scalar_of(aTHX_ r, s, got));
    }
    return got;
}

static bool
is_target(const op_t *o)
{
    return o->type == OP_PADSV || o->type == OP_RV2SV || o->type == OP_AELEM
           || o->type == OP_HELEM;
}

/* A scalar that something is assigned to. */
static items
target_of(pTHX_ rhei *r, state *s, op_t *o)
{
    items is;
    if (!is_target(o) && o->type != OP_ENTERSUB) {
        give_up(aTHX_ r, "no rule for an assignment to %s",
                PL_op_name[o->type]);
        return NOTHING;
    }
    if (o->var >= 0 && r->vars[o->var].perls
        && !may_write(r->vars[o->var].name)) {
        give_up(aTHX_ r, "%s %s",
                o->private & OPpLVAL_INTRO ? "local" : "a write to",
                r->vars[o->var].name);
        return NOTHING;
    }
    is = o->var >= 0 && r->vars[o->var].perls && r->vars[o->var].name[0] == '$'
             ? cells_at(aTHX_ r, just(aTHX_ r, WORLD), 0, 0)
             : op(aTHX_ r, s, o);
    if (!s->dead && o->type == OP_ENTERSUB
        && (!is.last || is.last->kind != ONE || !is.last->e.cells)) {
        give_up(aTHX_ r,
                is.last && is.last->kind == LIST
                    ? "a list that an lvalue sub gives, in an assignment"
                    : "an lvalue sub that gives no variable");
        return NOTHING;
    }
    if (!s->dead && is.last && !is.last->e.cells)
        s->dead = TRUE;
    return is;
}

/* $#a = v */
static void
set_last(pTHX_ rhei *r, state *s, set_t arrays, value_t v)
{
    set_t texts;
    const bool sure = known_texts(aTHX_ r, v, &texts) && r->sets[texts].n == 1;
    const IV last =
        sure ? SvIV(sv_mortalcopy(r->atoms[r->sets[texts].at[0]].text)) : 0;
    U32 i, k;
    atom a;
    EACH (r, arrays, i, a)
        if (a != WORLD && a != ABSENT) {
            const shape *was = parts(r, s, a);
            const bool only_one = sure && last < MOST_AT
                                  && r->sets[arrays].n == 1
                                  && !r->atoms[a].many;
            shape *to = new_shape(aTHX_ r, only_one && last + 1 < (IV)was->n
                                               ? (last < 0 ? 0 : (U32)last + 1)
                                               : was->n);
            for (k = 0; k < to->n; k++) {
                to->at[k] = was->at[k];
                if (!only_one)
                    to->at[k].cells = maybe_not(aTHX_ r, was->at[k].cells);
            }
            to->rest = only_one && last < (IV)was->n ? 0 : was->rest;
            put_shape(aTHX_ r, s, a, to);
            if (!only_one)
                vivify_part(aTHX_ r, s, a, THE_REST, FALSE);
            else if (last >= 0) {
                vivify_part(aTHX_ r, s, a, (atom)last, TRUE);
                /* what was behind it is gone */
                if (to->rest) {
                    const shape *now = parts(r, s, a);
                    to = new_shape(aTHX_ r, now->n);
                    for (k = 0; k < now->n; k++)
                        to->at[k] = now->at[k];
                    put_shape(aTHX_ r, s, a, to);
                }
            }
        }
}

/* What is assigned to is no scalar of its own: the length of an array, or a
 * part of a string. */
static items
assign_part(pTHX_ rhei *r, state *s, op_t *from, op_t *target, items is)
{
    op_t *k = target->first;
    items all[2], *each;
    value_t v;
    pin p;
    all[0] = one_value(aTHX_ r, scalar_of(aTHX_ r, s, is));
    HOLD(r, p, all, 1);
    if (target->type == OP_AV2ARYLEN) {
        all[1] = k && is_holder(k) ? holders(aTHX_ r, s, k) : NOTHING;
        if (!all[1].first)
            no_rule(aTHX_ r, target);
    }
    else {
        while (k && k->type != OP_PADSV && k->type != OP_RV2SV
               && k->type != OP_AELEM && k->type != OP_HELEM)
            k = k->type == OP_NULL && !k->first ? k->sibling : NULL;
        if (!k) {
            LET_GO(r, p);
            no_rule(aTHX_ r, target);
            return NOTHING;
        }
        all[1] = target_of(aTHX_ r, s, k);
        p.n = 2;
        if (!s->dead && !r->gave_up) {
            each = each_of(aTHX_ r, s, k->sibling, NULL);
            for (k = k->sibling; k && !s->dead; k = k->sibling, each++) {
                taken(aTHX_ r, s, k, target, *each, NOT_A_NUMBER,
                      MAYBE_NUMBER);
                converted(aTHX_ r, s, *each);
            }
        }
    }
    LET_GO(r, p);
    if (s->dead || r->gave_up)
        return NOTHING;
    v = all[0].first->e.v;
    may_die(aTHX_ r, s);
    if (target->type == OP_AV2ARYLEN) {
        takes(from, target, look(r, s, v), NOT_A_NUMBER, MAYBE_NUMBER);
        set_last(aTHX_ r, s, all[1].first->e.cells, v);
        return value(aTHX_ r, INT);
    }
    write_item(aTHX_ r, s, all[1].last, of_type(STR));
    return value(aTHX_ r, STR);
}

static items
assign_to(pTHX_ rhei *r, state *s, op_t *target, items from)
{
    items is;
    pin p;
    /* no variable has another type for it */
    if (target->type == OP_POS && !(target->private & OPpLVAL_INTRO)) {
        op(aTHX_ r, s, target->first);
        return s->dead ? NOTHING : value(aTHX_ r, INT | UNDEF);
    }
    if (target->var >= 0 && r->vars[target->var].perls
        && strchr("|!?", r->vars[target->var].name[1])
        && look(r, s, scalar_of(aTHX_ r, s, from)) & NOT_A_NUMBER) {
        give_up(aTHX_ r, "%s with what may be no number",
                r->vars[target->var].name);
        return NOTHING;
    }
    { /* it is read now, and a write that finding the target makes is seen too
       */
        entry e = entry_of(scalar_of(aTHX_ r, s, from));
        if (from.last && from.last->kind == ONE && from.last->e.cells) {
            e.cells = from.last->e.cells;
            e.fixed = TRUE;
        }
        from = NOTHING;
        add_item(aTHX_ r, &from)->e = e;
    }
    HOLD(r, p, &from, 1);
    if (target->type == OP_RV2GV) {
        is = assign_glob(aTHX_ r, s, target, from.first->e.v);
        LET_GO(r, p);
        return is;
    }
    r->written = target;
    is = target_of(aTHX_ r, s, target);
    LET_GO(r, p);
    if (s->dead || r->gave_up)
        return NOTHING;
    { /* $1 = $1 does nothing, where any other write to $1 dies */
        U32 i;
        atom a;
        if (r->sets[is.last->e.cells].n == 1)
            EACH (r, from.first->e.cells, i, a)
                if (r->atoms[a].how == BY_MATCH
                    && r->atoms[r->sets[is.last->e.cells].at[0]].how
                           == BY_MATCH) {
                    may_die(aTHX_ r, s);
                    return is;
                }
    }
    write_item(aTHX_ r, s, is.last, from.first->e.v);
    return is;
}

/* perl gives some ops the variable to write to, in place of an assignment
 * around them. */
static items
result(pTHX_ rhei *r, state *s, const op_t *o, value_t v)
{
    if (s->dead)
        return NOTHING;
    if (o->private & OPpTARGET_MY && PL_opargs[o->type] & OA_TARGLEX
        && o->var >= 0) {
        const set_t cells = lead(aTHX_ r, s, o->var);
        write_cells(aTHX_ r, s, cells, v);
        return cells_at(aTHX_ r, cells, r->vars[o->var].key,
                        just(aTHX_ r, r->vars[o->var].key));
    }
    return one_value(aTHX_ r, v);
}

/* The list from position i on. */
static list_t *
list_from(pTHX_ rhei *r, const list_t *l, U32 i)
{
    list_t *to = new_list(aTHX_ r);
    U32 k;
    to->n = l->n > i ? l->n - i : 0;
    to->always = l->always > i ? l->always - i : 0;
    to->more = l->more;
    to->parity = i > l->always ? 3 : SHIFTED(l->parity, i);
    for (k = 0; k < to->n; k++)
        to->at[k] = l->at[k + i];
    k = i > l->n ? (i - l->n) & 1 : 0;
    to->rest[0] = l->rest[k];
    to->rest[1] = l->rest[!k];
    if (i > l->always)
        to->rest[0] = to->rest[1] =
            join_entries(aTHX_ r, &to->rest[0], &to->rest[1]);
    return to;
}

static type_t
of_list(pTHX_ rhei *r, const state *s, const list_t *l)
{
    return look(r, s, list_any(aTHX_ r, l).v);
}

/* (list)[places] */
static items
list_slice(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *places = o->first;
    items *is;
    list_t *at, *l, *got;
    U32 i;
    if (!places || !places->sibling || places->sibling->sibling) {
        no_rule(aTHX_ r, o);
        return NOTHING;
    }
    is = each_of(aTHX_ r, s, places, NULL);
    if (s->dead)
        return NOTHING;
    at = read_list(aTHX_ r, s, is[0]);
    l = list_of(aTHX_ r, is[1]);
    all_converted(aTHX_ r, s, is[0]);
    takes(places, o, of_list(aTHX_ r, s, at) | MAYBE_NONE(at), NOT_A_NUMBER,
          MAYBE_NUMBER);
    got = new_list(aTHX_ r);
    for (i = 0; i < at->n + 2; i++) {
        const entry *where = i < at->n ? &at->at[i] : &at->rest[i - at->n];
        const entry undef = entry_of(of_type(UNDEF));
        entry e = NO_ENTRY;
        set_t texts;
        U32 k;
        atom t;
        if (!where->v.type)
            continue;
        if (known_texts(aTHX_ r, where->v, &texts))
            EACH (r, texts, k, t) {
                const IV n = SvIV(sv_mortalcopy(r->atoms[t].text));
                entry one;
                if (n >= 0)
                    one = list_at(
                        aTHX_ r, l,
                        n < 2 * MOST_LIST ? (U32)n : MOST_LIST + ((U32)n & 1));
                else if (l->n == l->always && !l->more)
                    one = -n <= (IV)l->n ? l->at[l->n + n] : undef;
                else {
                    one = list_any(aTHX_ r, l);
                    if (n < -1 || !l->always)
                        one = join_entries(aTHX_ r, &one, &undef);
                }
                e = join_entries(aTHX_ r, &e, &one);
            }
        else {
            e = list_any(aTHX_ r, l);
            e = join_entries(aTHX_ r, &e, &undef);
        }
        if (i < at->always)
            list_push(aTHX_ r, got, e);
        else
            place(aTHX_ r, got, &e, got->always, 3);
    }
    if (at->always < at->n || at->more)
        got->parity = 3;
    if (want_of(r, o) != G_LIST) {
        /* the last, which is still the variable that it was */
        items last = NOTHING;
        entry e;
        if (got->n == got->always && !got->more && got->n && l->always)
            e = got->at[got->n - 1];
        else {
            const entry any = list_any(aTHX_ r, got),
                        undef = entry_of(of_type(UNDEF));
            e = join_entries(aTHX_ r, &any, &undef);
        }
        add_item(aTHX_ r, &last)->e = e;
        return last;
    }
    /* nothing gives nothing */
    if (!l->n && !l->more)
        return NOTHING;
    return l->always ? a_list(aTHX_ r, got)
                     : any_number(aTHX_ r, list_any(aTHX_ r, got));
}

/* substr as a value, or with a fourth argument, which it writes there */
static items
part_of_string(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *k = o->first, *a[4];
    items *is;
    int n = 0, i;
    while (k && k->type == OP_NULL && !k->first)
        k = k->sibling;
    is = each_of(aTHX_ r, s, k, NULL);
    if (s->dead)
        return NOTHING;
    for (; k; k = k->sibling) {
        if (n == 4)
            break;
        a[n++] = k;
    }
    if (k || n < 2 || (n == 4 && !is_target(a[0]))
        || (n < 4 && o->flags & OPf_MOD && a[0]->type != OP_CONST
            && !is_target(a[0]))) {
        no_rule(aTHX_ r, o);
        return NOTHING;
    }
    for (i = 0; i < n; i++) {
        const bool is_number = i == 1 || i == 2;
        /* perl reads the string when it reads the piece */
        if (!i && n < 4 && o->flags & OPf_MOD)
            continue;
        taken(aTHX_ r, s, a[i], o, is[i],
              is_number ? NOT_A_NUMBER : NOT_A_STRING,
              is_number ? MAYBE_NUMBER : MAYBE_STRING);
        if (is_number)
            converted(aTHX_ r, s, is[i]);
    }
    if (n == 4) {
        if (a[0]->var >= 0 && r->vars[a[0]->var].perls) {
            give_up(aTHX_ r, "a write to %s", r->vars[a[0]->var].name);
            return NOTHING;
        }
        write_item(aTHX_ r, s, is[0].last, of_type(STR));
    }
    /* for a sub or a foreach, which may write there */
    if (n < 4 && o->flags & OPf_MOD && a[0]->type != OP_CONST) {
        set_t pieces = 0;
        U32 c;
        atom cell;
        EACH (r, is[0].last->e.cells, c, cell)
            if (cell != ABSENT) {
                /* (a piece of a piece may be all of it) */
                const bool is_piece = r->atoms[cell].how == BY_PIECE;
                const atom piece =
                    is_piece ? cell
                             : atom_by(aTHX_ r, BY_PIECE, CELL, cell, 0);
                if (!is_piece)
                    make(aTHX_ r, s, piece);
                put_value(aTHX_ r, s, piece, of_type(STR | UNDEF));
                pieces = both(aTHX_ r, pieces, just(aTHX_ r, piece));
            }
        return cells_at(aTHX_ r, pieces, 0, 0);
    }
    /* undef from outside of the string */
    return result(aTHX_ r, s, o, of_type(STR | UNDEF));
}

/* An array with these variables themselves in it. */
static shape *
shape_of(pTHX_ rhei *r, const list_t *l)
{
    shape *to = new_shape(aTHX_ r, l->n);
    U32 i;
    for (i = 0; i < l->n; i++) {
        to->at[i].part = i;
        to->at[i].cells = i < l->always ? l->at[i].cells
                                        : maybe_not(aTHX_ r, l->at[i].cells);
    }
    if (l->more)
        to->rest =
            without(aTHX_ r, both(aTHX_ r, l->rest[0].cells, l->rest[1].cells),
                    ABSENT);
    return to;
}

/* @a = sort @a, and the same with reverse: perl moves what is in the array,
 * and copies nothing. */
static items
in_place(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *k = o->first ? o->first->first : NULL, *array;
    items is;
    set_t arrays;
    atom a;
    U32 i;
    while (k && k->sibling)
        k = k->sibling;
    if (!k || (k->type != OP_REVERSE && k->type != OP_SORT)) {
        no_rule(aTHX_ r, o);
        return NOTHING;
    }
    for (array = k->first; array && array->sibling; array = array->sibling)
        NOOP;
    if (!array || !is_holder(array)) {
        no_rule(aTHX_ r, o);
        return NOTHING;
    }
    is = op(aTHX_ r, s, k);
    if (s->dead)
        return NOTHING;
    arrays = lead(aTHX_ r, s, array->var);
    EACH (r, arrays, i, a)
        if (a != WORLD && a != ABSENT) {
            const shape *to = shape_of(aTHX_ r, list_of(aTHX_ r, is));
            if (r->sets[arrays].n > 1 || r->atoms[a].many) {
                const bool grew = r->grew;
                to = meet_arrays(aTHX_ r, parts(r, s, a), to);
                r->grew = grew;
            }
            put_shape(aTHX_ r, s, a, to);
        }
    return is;
}

/* A list assignment passes over perl's own undef, true, false and zero, which
 * a call or a foreach may have led to. Any other constant makes it die. */
static void
write_listed(pTHX_ rhei *r, state *s, item *to, value_t v)
{
    U32 i;
    atom a;
    EACH (r, to->e.cells, i, a)
        if (a != ABSENT && r->atoms[a].fixed) {
            const type_t held = content(aTHX_ r, s, a).type;
            if (held & UNDEFS)
                v = with_type(aTHX_ r, v, UNDEF);
            v = with_type(aTHX_ r, v, held & (BOOL_ | INT));
        }
    write_item(aTHX_ r, s, to, v);
}

/* `got`, if wanted: the list that was assigned, and the first target if it is
 * a scalar. */
static items
list_assign(pTHX_ rhei *r, state *s, op_t *o, list_t **got, items *targets_got)
{
    op_t *right = o->first, *left = right ? right->sibling : NULL, *k;
    items from, targets = NOTHING, all[2];
    pin p;
    U32 i = 0;
    list_t *l;
    /* keys that are no strings: the list that comes back has them as they were
     */
    value_t odd = NOTHING_YET;
    int want = want_of(r, o);
    if (!left || left->type != OP_NULL || left->was != OP_LIST) {
        no_rule(aTHX_ r, o);
        return NOTHING;
    }
    from = op(aTHX_ r, s, right);
    if (s->dead)
        return NOTHING;
    /* all of it is read before the first write */
    all[0] = settle(aTHX_ r, s, from);
    all[1] = NOTHING;
    HOLD(r, p, all, 2);
    /* first perl finds all the targets */
    for (k = left->first; k && !s->dead && !r->gave_up; k = k->sibling) {
        items is;
        if (k->type == OP_PUSHMARK || k->type == OP_STUB)
            continue;
        if (is_holder(k))
            is = holders(aTHX_ r, s, k);
        else if (k->type == OP_UNDEF && !k->first)
            is = one_value(aTHX_ r, of_type(UNDEF));
        else if (k->type == OP_ASLICE || k->type == OP_HSLICE)
            is = op(aTHX_ r, s, k);
        else {
            r->written = k;
            is = target_of(aTHX_ r, s, k);
        }
        if (is.first) {
            item *it;
            /* it marks a container */
            is.first->settled = is_holder(k) ? (value_t *)k : NULL;
        }
        append(&all[1], is);
    }
    l = read_list(aTHX_ r, s, all[0]);
    {
        items held = a_list(aTHX_ r, l);
        pin q;
        item *t;
        HOLD(r, q, &held, 1);
        for (t = all[1].first; t && !s->dead && !r->gave_up; t = t->next) {
            const op_t *in = (const op_t *)t->settled;
            if (!in) {
                const entry e = list_at(aTHX_ r, l, i++);
                /* a slice with any number of places */
                if (t->kind == LIST) {
                    const list_t *from_here = list_from(aTHX_ r, l, i - 1);
                    const value_t v = with_type(
                        aTHX_ r, list_any(aTHX_ r, from_here).v, UNDEF);
                    U32 j, c;
                    atom cell;
                    for (j = 0; j < t->list->n + 2; j++)
                        EACH (r,
                              (j < t->list->n ? &t->list->at[j]
                                              : &t->list->rest[j - t->list->n])
                                  ->cells,
                              c, cell)
                            if (cell != ABSENT)
                                write_cells(aTHX_ r, s,
                                            both(aTHX_ r, just(aTHX_ r, cell),
                                                 just(aTHX_ r, WORLD)),
                                            v);
                    { /* and what comes next may be any of the rest */
                        list_t *rest = new_list(aTHX_ r);
                        rest->more = TRUE;
                        rest->parity = 3;
                        rest->rest[0] = rest->rest[1] =
                            list_any(aTHX_ r, from_here);
                        l = rest;
                    }
                    continue;
                }
                if (t->kind != ONE) {
                    no_rule(aTHX_ r, o);
                    break;
                }
                if (t->e.cells)
                    write_listed(aTHX_ r, s, t, e.v);
                else
                    ((item *)t)->e.v =
                        e.v; /* undef: the list has what would go there */
                continue;
            }
            clear_container(aTHX_ r, s, t->e.cells);
            if (is_hash(in)) {
                items rest =
                    i ? a_list(aTHX_ r, list_from(aTHX_ r, l, i)) : all[0];
                const list_t *its = i ? rest.first->list : l;
                op_t *says = o;
                const char *said = says->says;
                says->says = NULL;
                if (its->n == 1 && its->always == 1 && !its->more
                    && !(look(r, s, its->at[0].v) & ~(type_t)(KNOWN | WILD)))
                    says->says =
                        "Reference found where even-sized list expected";
                else if (its->parity == 2)
                    says->says = "Odd number of elements in hash assignment";
                else if (its->parity != 2)
                    says->fine = TRUE;
                /* not the same each time */
                if (said && said != says->says) {
                    says->fine = TRUE;
                    says->says = said;
                }
                put_pairs(aTHX_ r, s, t->e.cells, &rest);
                odd = list_any(aTHX_ r, its).v;
                if (!(odd.type
                      & (REFS | BOOL_ | UNDEFS | FLOAT | DUAL | GLOB)))
                    odd = NOTHING_YET;
            }
            else
                push_list(aTHX_ r, s, t->e.cells,
                          i ? list_from(aTHX_ r, l, i) : l);
            i = MOST_LIST + 1;
            { /* nothing is left */
                list_t *none = new_list(aTHX_ r);
                l = none;
            }
        }
        l = held.first->list;
        LET_GO(r, q);
    }
    LET_GO(r, p);
    if (s->dead || r->gave_up)
        return NOTHING;
    if (got)
        *got = l;
    if (targets_got)
        *targets_got = all[1];
    if (want == G_LIST) {
        const item *t;
        for (t = all[1].first; t; t = t->next) {
            const op_t *in = (const op_t *)t->settled;
            if (in && is_hash(in) && odd.type) {
                const list_t *pairs =
                    list_of(aTHX_ r, pairs_of(aTHX_ r, s, t->e.cells));
                entry any = list_any(aTHX_ r, pairs);
                any =
                    entry_of(join(aTHX_ r, read_entry(aTHX_ r, s, &any), odd));
                append(&targets, any_number(aTHX_ r, any));
            }
            else if (in)
                append(&targets, is_hash(in)
                                     ? pairs_of(aTHX_ r, s, t->e.cells)
                                     : elements_of(aTHX_ r, s, t->e.cells));
            else
                append(&targets, t->e.cells ? cells_at(aTHX_ r, t->e.cells,
                                                       t->path, t->via)
                                            : one_value(aTHX_ r, t->e.v));
        }
        return targets;
    }
    /* how many on the right */
    return one_value(aTHX_ r, l->n == l->always && !l->more
                                  ? number_value(aTHX_ r, l->n)
                                  : of_type(INT));
}

/* -- tests */

static items
ways_meet(pTHX_ rhei *r, state *s, state *other, items gave, items other_gave);

static value_t class_names(pTHX_ rhei *r, const state *s, value_t v);
/* what a test of a reference asks. The text is a class, a method, what ref
 * gives, or what reftype gives */
enum { IS_BLESSED, IS_REF, IS_OBJECT, IS_A, CAN, IS_NAMED, IS_KIND };
static void split_refs(pTHX_ rhei *r, state *s, value_t v, int how, SV *text,
                       value_t *yes, value_t *no);

static void
fork_on(pTHX_ rhei *r, state *s, state **no, items is, value_t yes_v,
        value_t no_v, items *if_yes, items *if_no)
{
    *no = copy_state(aTHX_ r, s);
    *if_yes = *if_no = NOTHING;
    if (s->dead)
        return;
    if (is.last && is.last->kind == ONE && is.last->e.cells
        && !is.last->e.fixed) {
        item one = *is.last;
        if (!is_old(r, &one)) {
            if (yes_v.type)
                know(aTHX_ r, s, &one, yes_v);
            one.born = r->now; /* (that was no write) */
            if (no_v.type)
                know(aTHX_ r, *no, &one, no_v);
        }
    }
    *if_yes = one_value(aTHX_ r, yes_v);
    *if_no = one_value(aTHX_ r, no_v);
    /* still the variable, for a later write */
    if (is.last && is.last->kind == ONE && is.last->e.cells) {
        if_yes->first->e.cells = if_no->first->e.cells = is.last->e.cells;
        if_yes->first->e.fixed = if_no->first->e.fixed = TRUE;
        if_yes->first->e.mixed = if_no->first->e.mixed = is.last->e.mixed;
    }
    if (!yes_v.type)
        s->dead = TRUE;
    if (!no_v.type)
        (*no)->dead = TRUE;
}

/* An array or a hash as a test: is there something in it? */
static void
test_holder(pTHX_ rhei *r, state *s, op_t *o, state **no, items *if_yes,
            items *if_no)
{
    const items is = holders(aTHX_ r, s, o);
    set_t in;
    bool full = TRUE, empty = TRUE;
    U32 i;
    atom a;
    *no = copy_state(aTHX_ r, s);
    *if_yes = one_value(aTHX_ r, of_type(INT));
    *if_no = one_value(aTHX_ r, number_value(aTHX_ r, 0));
    if (s->dead || r->gave_up) {
        s->dead = (*no)->dead = TRUE;
        return;
    }
    in = is.first->e.cells;
    EACH (r, in, i, a) {
        const shape *h = parts(r, s, a);
        U32 k;
        bool some = FALSE;
        if (a == WORLD) {
            full = empty = FALSE;
            continue;
        }
        for (k = 0; k < h->n; k++)
            if (!has_atom(r, h->at[k].cells, ABSENT))
                some = TRUE;
        if (!some || r->atoms[a].many)
            full = FALSE;
        if (h->n || h->rest)
            empty = FALSE;
    }
    if (full) {
        *if_yes = one_value(
            aTHX_ r, that_is(aTHX_ r, count_of(aTHX_ r, s, in), TRUE, FALSE));
        (*no)->dead = TRUE;
        return;
    }
    if (empty) {
        s->dead = TRUE;
        return;
    }
    if (r->sets[in].n == 1 && !r->atoms[r->sets[in].at[0]].many) {
        const shape *h;
        a = r->sets[in].at[0];
        h = parts(r, s, a);
        if (r->atoms[a].kind == ARRAY)
            put_part(aTHX_ r, s, a, 0,
                     h->n ? without(aTHX_ r, h->at[0].cells, ABSENT)
                          : h->rest);
        else if (h->n == 1 && !h->rest)
            put_part(aTHX_ r, s, a, h->at[0].part,
                     without(aTHX_ r, h->at[0].cells, ABSENT));
        put_shape(aTHX_ r, *no, a, new_shape(aTHX_ r, 0));
    }
}

/* The array has at least so many elements here, and at most so many. */
static void
has_so_many(pTHX_ rhei *r, state *s, atom array, NV least, NV most)
{
    const shape *h = parts(r, s, array);
    shape *to;
    U32 i, n = h->n;
    if (s->dead)
        return;
    if (most < 0) {
        s->dead = TRUE;
        return;
    }
    if (least > MOST_AT)
        least = MOST_AT;
    if (least > n)
        n = (U32)least;
    if (most < n)
        n = (U32)most;
    for (i = n; i < h->n; i++)
        if (!has_atom(r, h->at[i].cells, ABSENT)) {
            s->dead = TRUE;
            return;
        }
    if (least > n) {
        s->dead = TRUE;
        return;
    }
    to = new_shape(aTHX_ r, n);
    for (i = 0; i < n; i++) {
        to->at[i].part = i;
        to->at[i].cells =
            i < h->n ? h->at[i].cells : maybe_not(aTHX_ r, h->rest);
        if (i < least)
            to->at[i].cells = without(aTHX_ r, to->at[i].cells, ABSENT);
        if (!to->at[i].cells) {
            s->dead = TRUE;
            return;
        }
    }
    to->rest = most <= n ? 0 : h->rest;
    while (to->n && to->at[to->n - 1].cells == just(aTHX_ r, ABSENT)
           && !to->rest)
        to->n--;
    put_shape(aTHX_ r, s, array, to);
}

/* @_ > 2: what each way tells of the number of the elements. */
static bool
test_count(pTHX_ rhei *r, state *s, op_t *o, state **no, items *if_yes,
           items *if_no)
{
    op_t *a = o->first, *b = a ? a->sibling : NULL;
    bool may_be = FALSE, may_not = FALSE;
    items is;
    value_t v;
    set_t in, is_n, texts;
    NV than;
    U32 i;
    atom t;
    if (!b || !is_holder(a) || is_hash(a) || b->type != OP_CONST
        || !known_texts(aTHX_ r, b->constant, &texts) || r->sets[texts].n != 1
        || !(b->constant.type & INT))
        return FALSE;
    than = SvNV(sv_mortalcopy(r->atoms[r->sets[texts].at[0]].text));
    is = holders(aTHX_ r, s, a);
    in = s->dead || r->gave_up ? 0 : is.first->e.cells;
    v = count_of(aTHX_ r, s, in);
    if (!in || !known_texts(aTHX_ r, v, &is_n))
        may_be = may_not = TRUE;
    else
        EACH (r, is_n, i, t) {
            const NV n = SvNV(sv_mortalcopy(r->atoms[t].text));
            const bool so = o->type == OP_EQ   ? n == than
                            : o->type == OP_NE ? n != than
                            : o->type == OP_LT ? n < than
                            : o->type == OP_GT ? n > than
                            : o->type == OP_LE ? n <= than
                                               : n >= than;
            if (so)
                may_be = TRUE;
            else
                may_not = TRUE;
        }
    *no = copy_state(aTHX_ r, s);
    if (!may_be)
        s->dead = TRUE;
    if (!may_not)
        (*no)->dead = TRUE;
    if (in && r->sets[in].n == 1 && r->sets[in].at[0] != WORLD
        && !r->atoms[r->sets[in].at[0]].many) {
        const NV all = NV_MAX;
        state *yes = s, *not= *no;
        int is_so = o->type;
        t = r->sets[in].at[0];
        /* the same as the other way of ==, >= and > */
        if (is_so == OP_NE || is_so == OP_LT || is_so == OP_LE) {
            yes = *no;
            not= s;
            is_so = is_so == OP_NE ? OP_EQ : is_so == OP_LT ? OP_GE : OP_GT;
        }
        has_so_many(aTHX_ r, yes, t, is_so == OP_GT ? than + 1 : than,
                    is_so == OP_EQ ? than : all);
        if (is_so != OP_EQ)
            has_so_many(aTHX_ r, not, t, 0, is_so == OP_GT ? than : than - 1);
        else if (than == 0)
            has_so_many(aTHX_ r, not, t, 1, all);
    }
    *if_yes = value(aTHX_ r, TRUE_);
    *if_no = value(aTHX_ r, FALSE_);
    return TRUE;
}

/* The value of the items is one of these texts, or is not. */
static bool
test_text(pTHX_ rhei *r, state *s, op_t *o, state **no, items *if_yes,
          items *if_no)
{
    op_t *a = o->first, *b = a->sibling;
    const bool is_ne = o->type == OP_SNE;
    items is;
    value_t v, yes_v, no_v;
    set_t texts;
    atom t;
    if (!b || b->type != OP_CONST || !known_texts(aTHX_ r, b->constant, &texts)
        || r->sets[texts].n != 1)
        return FALSE;
    t = r->sets[texts].at[0];
    /* ref($x) eq 'ARRAY' tells what $x is */
    if ((a->type == OP_REF || a->type == OP_REFTYPE) && a->first) {
        is = op(aTHX_ r, s, a->first);
        if (s->dead || !is.last) {
            *no = copy_state(aTHX_ r, s);
            *if_yes = *if_no = NOTHING;
            return TRUE;
        }
        v = scalar_of(aTHX_ r, s, is);
        split_refs(aTHX_ r, s, v, a->type == OP_REF ? IS_NAMED : IS_KIND,
                   r->atoms[t].text, is_ne ? &no_v : &yes_v,
                   is_ne ? &yes_v : &no_v);
        fork_on(aTHX_ r, s, no, is, yes_v, no_v, if_yes, if_no);
        *if_yes = value(aTHX_ r, TRUE_);
        *if_no = value(aTHX_ r, FALSE_);
        return TRUE;
    }
    is = op(aTHX_ r, s, a);
    if (s->dead) {
        *no = copy_state(aTHX_ r, s);
        *if_yes = *if_no = NOTHING;
        return TRUE;
    }
    v = taken(aTHX_ r, s, a, o, is, NOT_A_STRING, MAYBE_STRING);
    yes_v = no_v = v;
    if (SvCUR(r->atoms[t].text))
        yes_v = limit(aTHX_ r, yes_v, ~(type_t)(UNDEFS | FALSE_));
    if (!last_in(aTHX_ r->atoms[t].text, "(0x"))
        yes_v = limit(aTHX_ r, yes_v, ~(type_t)REFS);
    if (yes_v.type & LISTED) {
        if (!has_atom(r, yes_v.set, t))
            yes_v = limit(aTHX_ r, yes_v, REFS | BOOL_ | UNDEFS);
        else
            yes_v.set = both(aTHX_ r, texts_only(aTHX_ r, yes_v.set, FALSE),
                             just(aTHX_ r, t));
    }
    if (v.type & LISTED && has_atom(r, v.set, t)) {
        no_v.set = without(aTHX_ r, no_v.set, t);
        if (!texts_only(aTHX_ r, no_v.set, TRUE))
            no_v = limit(aTHX_ r, no_v, ~(type_t)(TEXTS & ~BOOL_));
    }
    if (is_ne) {
        const value_t swap = yes_v;
        yes_v = no_v;
        no_v = swap;
    }
    fork_on(aTHX_ r, s, no, is, yes_v, no_v, if_yes, if_no);
    *if_yes = value(aTHX_ r, TRUE_);
    *if_no = value(aTHX_ r, FALSE_);
    return TRUE;
}

static void try_pattern(pTHX_ rhei *r, state *s, op_t *o, state **no,
                        items *won, items *lost);

/* Runs a test. s is then where it holds, and *no where it fails, with what
 * each knows of the value. */
static void
test(pTHX_ rhei *r, state *s, op_t *o, bool is_defined, state **no,
     items *if_yes, items *if_no)
{
    items is;
    value_t v, yes_v, no_v;
    if (s->dead) {
        *no = copy_state(aTHX_ r, s);
        *if_yes = *if_no = NOTHING;
        return;
    }
    if (o->line) {
        r->line = o->line;
        r->file = o->file;
    }
    if (!is_defined)
        switch (o->type) {
        case OP_NULL:
        case OP_SCOPE:
            /* the last of its kids is the test */
            if (o->type == OP_SCOPE || !o->was || o->was == OP_NULL
                || o->was == OP_NOT) {
                op_t *k = o->first;
                if (k && k->sibling && k->sibling->type == OP_READLINE
                    && k->sibling->flags & OPf_STACKED)
                    break;
                for (; k && k->sibling; k = k->sibling)
                    if (!IS_STATEMENT(k))
                        op(aTHX_ r, s, k);
                if (k && !IS_STATEMENT(k)) {
                    test(aTHX_ r, s, k, FALSE, no, if_yes, if_no);
                    return;
                }
            }
            break;
        case OP_NOT: {
            state *yes = NULL;
            test(aTHX_ r, s, o->first, FALSE, &yes, if_yes, if_no);
            *no = copy_state(aTHX_ r, s);
            *s = *yes;
            *if_yes = value(aTHX_ r, TRUE_);
            *if_no = value(aTHX_ r, FALSE_);
            return;
        }
        case OP_EQ:
        case OP_NE:
        case OP_LT:
        case OP_GT:
        case OP_LE:
        case OP_GE:
            if (test_count(aTHX_ r, s, o, no, if_yes, if_no))
                return;
            break;
        case OP_AND:
        case OP_OR: {
            const bool is_and = o->type == OP_AND;
            state *no_a, *no_b, *kept;
            items yes_a, yes_b, no_is_a, no_is_b;
            test(aTHX_ r, s, o->first, FALSE, &no_a, &yes_a, &no_is_a);
            if (is_and) {
                test(aTHX_ r, s, o->first->sibling, FALSE, &no_b, &yes_b,
                     &no_is_b);
                *if_yes = yes_b;
                *if_no = ways_meet(aTHX_ r, no_a, no_b, no_is_a, no_is_b);
                *no = no_a;
            }
            else {
                kept = no_a;
                test(aTHX_ r, kept, o->first->sibling, FALSE, &no_b, &yes_b,
                     &no_is_b);
                *if_yes = ways_meet(aTHX_ r, s, kept, yes_a, yes_b);
                *if_no = no_is_b;
                *no = no_b;
            }
            return;
        }
        case OP_DEFINED:
            if (o->first && !o->first->sibling
                && (o->first->type == OP_BLESSED
                    || o->first->type == OP_REFTYPE
                    || o->first->type == OP_REFADDR)
                && o->first->first) {
                is = op(aTHX_ r, s, o->first->first);
                v = scalar_of(aTHX_ r, s, is);
                if (!is.last)
                    break;
                split_refs(aTHX_ r, s, v,
                           o->first->type == OP_BLESSED ? IS_OBJECT : IS_REF,
                           NULL, &yes_v, &no_v);
                if (o->first->type != OP_BLESSED) {
                    yes_v = limit(aTHX_ r, v, REFS);
                    no_v = limit(aTHX_ r, v, ~(type_t)REFS);
                }
                fork_on(aTHX_ r, s, no, is, yes_v, no_v, if_yes, if_no);
                *if_yes = value(aTHX_ r, TRUE_);
                *if_no = value(aTHX_ r, FALSE_);
                return;
            }
            if (o->first
                && (is_target(o->first) || o->first->type == OP_NULL
                    || o->first->type == OP_SASSIGN)
                && !o->first->sibling) {
                test(aTHX_ r, s, o->first, TRUE, no, if_yes, if_no);
                *if_yes = value(aTHX_ r, TRUE_);
                *if_no = value(aTHX_ r, FALSE_);
                return;
            }
            break;
        case OP_REF:
            if (!o->first)
                break;
            is = op(aTHX_ r, s, o->first);
            v = scalar_of(aTHX_ r, s, is);
            if (!is.last)
                break;
            split_refs(aTHX_ r, s, v, IS_REF, NULL, &yes_v, &no_v);
            fork_on(aTHX_ r, s, no, is, yes_v, no_v, if_yes, if_no);
            *if_yes = value(aTHX_ r, STR);
            *if_no =
                value(aTHX_ r,
                      limit(aTHX_ r, no_v, REFS).type ? FALSE_ | INT : FALSE_);
            return;
        case OP_REFTYPE:
        case OP_REFADDR:
            is = op(aTHX_ r, s, o->first);
            v = scalar_of(aTHX_ r, s, is);
            if (!is.last)
                break;
            fork_on(aTHX_ r, s, no, is, limit(aTHX_ r, v, REFS),
                    limit(aTHX_ r, v, ~(type_t)REFS), if_yes, if_no);
            *if_yes = value(aTHX_ r, o->type == OP_REFTYPE ? STR : INT);
            *if_no = value(aTHX_ r, UNDEF);
            return;
        case OP_BLESSED:
            is = op(aTHX_ r, s, o->first);
            v = scalar_of(aTHX_ r, s, is);
            if (!is.last)
                break;
            takes(o->first, o, look(r, s, v), 0, 0);
            split_refs(aTHX_ r, s, v, IS_BLESSED, NULL, &yes_v, &no_v);
            fork_on(aTHX_ r, s, no, is, yes_v, no_v, if_yes, if_no);
            *if_yes = value(aTHX_ r, STR);
            *if_no =
                value(aTHX_ r,
                      limit(aTHX_ r, no_v, REFS).type ? UNDEF | INT : UNDEF);
            return;
        case OP_ENTERSUB: { /* $x->can('run') and $x->isa('Dog') */
            op_t *k = o->first, *what, *last;
            set_t texts;
            SV *text;
            if (k && k->type == OP_NULL && k->was == OP_LIST)
                k = k->first;
            if (k && k->type == OP_PUSHMARK)
                k = k->sibling;
            if (o->asks_number) {
                is = op(aTHX_ r, s, k);
                v = scalar_of(aTHX_ r, s, is);
                if (!is.last)
                    break;
                value_t yes_n =
                    limit(aTHX_ r, v, NUMBER & ~FALSE_ | STR | DUAL);
                if (yes_n.type & STR)
                    yes_n.type |= CLEAN;
                fork_on(aTHX_ r, s, no, is, yes_n,
                        limit(aTHX_ r, v, ~(type_t)(TRUE_ | INT | FLOAT)),
                        if_yes, if_no);
                *if_yes = value(aTHX_ r, TRUE_);
                *if_no = value(aTHX_ r, FALSE_);
                return;
            }
            what = k ? k->sibling : NULL;
            last = what ? what->sibling : NULL;
            if (!last || last->sibling || !last->method || last->klass
                || last->is_super || what->type != OP_CONST)
                break;
            if (k->var < 0 || (k->type != OP_PADSV && k->type != OP_RV2SV)
                || !known_texts(aTHX_ r, what->constant, &texts)
                || r->sets[texts].n != 1)
                break;
            text = last->method;
            if (!text_is(aTHX_ text, "can") && !text_is(aTHX_ text, "isa"))
                break;
            {
                const sub_t *sub;
                for (sub = r->subs; sub; sub = sub->next)
                    if (sv_eq(sub->name, text))
                        break;
                if (sub)
                    break; /* it has one of its own */
            }
            is = op(aTHX_ r, s, o);
            if (s->dead || r->gave_up) {
                *no = copy_state(aTHX_ r, s);
                *if_yes = *if_no = NOTHING;
                return;
            }
            v = scalar_of(aTHX_ r, s, is);
            yes_v = that_is(aTHX_ r, v, TRUE, FALSE);
            no_v = that_is(aTHX_ r, v, FALSE, FALSE);
            {
                const bool never = !yes_v.type, always = !no_v.type;
                const items gives = one_value(aTHX_ r, yes_v),
                            gives_not = one_value(aTHX_ r, no_v);
                value_t named;
                is = op(aTHX_ r, s, k);
                v = scalar_of(aTHX_ r, s, is);
                named = limit(aTHX_ r, v, TEXTS);
                split_refs(aTHX_ r, s, v,
                           text_is(aTHX_ text, "can") ? CAN : IS_A,
                           r->atoms[r->sets[texts].at[0]].text, &yes_v, &no_v);
                fork_on(aTHX_ r, s, no, is,
                        never ? NOTHING_YET : join(aTHX_ r, yes_v, named),
                        always ? NOTHING_YET : no_v, if_yes, if_no);
                *if_yes = gives;
                *if_no = gives_not;
            }
            return;
        }
        case OP_ISA: {
            const op_t *class = o->first ? o->first->sibling : NULL;
            set_t texts;
            const sub_t *sub;
            if (!class || class->type != OP_CONST
                || !known_texts(aTHX_ r, class->constant, &texts)
                || r->sets[texts].n != 1)
                break;
            for (sub = r->subs; sub && strNE(SvPV_nolen(sub->name), "isa");
                 sub = sub->next)
                NOOP;
            if (sub)
                break;
            is = op(aTHX_ r, s, o->first);
            v = scalar_of(aTHX_ r, s, is);
            if (!is.last)
                break;
            split_refs(aTHX_ r, s, v, IS_A,
                       r->atoms[r->sets[texts].at[0]].text, &yes_v, &no_v);
            fork_on(aTHX_ r, s, no, is, yes_v, no_v, if_yes, if_no);
            *if_yes = value(aTHX_ r, TRUE_);
            *if_no = value(aTHX_ r, FALSE_);
            return;
        }
        case OP_SEQ:
        case OP_SNE:
            if (test_text(aTHX_ r, s, o, no, if_yes, if_no))
                return;
            break;
        case OP_MATCH:
        case OP_SUBST:
            if (is_defined || (o->type == OP_SUBST && o->pat->keeps))
                break;
            try_pattern(aTHX_ r, s, o, no, if_yes, if_no);
            return;
        case OP_PADAV:
        case OP_PADHV:
        case OP_RV2AV:
        case OP_RV2HV:
            if (o->flags & OPf_REF || match_holder(r, o))
                break;
            test_holder(aTHX_ r, s, o, no, if_yes, if_no);
            return;
        case OP_EXISTS: {
            const op_t *k = o->first;
            if (!k || (k->was != OP_HELEM && k->was != OP_AELEM)
                || match_holder(r, k->first))
                break;
            is = elem(aTHX_ r, s, (op_t *)k);
            *no = copy_state(aTHX_ r, s);
            *if_yes = value(aTHX_ r, TRUE_);
            *if_no = value(aTHX_ r, FALSE_);
            if (s->dead || !is.last) {
                s->dead = (*no)->dead = TRUE;
                return;
            }
            /* it may be a gap */
            if (k->was == OP_AELEM
                && contents(aTHX_ r, s,
                            without(aTHX_ r, is.last->e.cells, ABSENT))
                           .type
                       & UNDEF)
                return;
            if (!has_atom(r, is.last->e.cells, ABSENT)
                && !has_atom(r, is.last->e.cells, WORLD))
                (*no)->dead = TRUE;
            if (!without(aTHX_ r, is.last->e.cells, ABSENT))
                s->dead = TRUE;
            else if (is.last->holder && !r->atoms[is.last->holder].many) {
                put_part(aTHX_ r, s, is.last->holder, is.last->part,
                         without(aTHX_ r, is.last->e.cells, ABSENT));
                put_part(aTHX_ r, *no, is.last->holder, is.last->part,
                         just(aTHX_ r, ABSENT));
            }
            return;
        }
        case OP_AASSIGN: {
            list_t *l = NULL;
            items targets = NOTHING;
            item *t;
            U32 i, least;
            const set_t matched = name_now(r, s, MATCHED);
            op_t *m = o->first ? o->first->first : NULL, *k;
            bool other = FALSE;
            if (m && m->type == OP_PUSHMARK)
                m = m->sibling;
            if (m && (m->type != OP_MATCH || m->sibling))
                m = NULL;
            /* so another may be the last */
            for (k = m ? m->first : NULL; k; k = k->sibling)
                if (k->has_match)
                    other = TRUE;
            if (m && o->first->sibling && o->first->sibling->has_match)
                other = TRUE;
            is = list_assign(aTHX_ r, s, o, &l, &targets);
            *no = copy_state(aTHX_ r, s);
            *if_yes = value(aTHX_ r, INT);
            *if_no = one_value(aTHX_ r, number_value(aTHX_ r, 0));
            if (s->dead || !l)
                return;
            if (l->always)
                (*no)->dead = TRUE;
            if (!l->n && !l->more)
                s->dead = TRUE;
            if (s->dead || l->always)
                return;
            /* there is one, so these positions were there */
            least = l->parity == 1 ? 2 : 1;
            if (m) { /* and it matched */
                if (m->pat->known && !m->pat->empty && m->pat->n)
                    least = m->pat->n;
                if (!other) {
                    put_name(aTHX_ r, s, MATCHED, m->matched);
                    put_name(aTHX_ r, *no, MATCHED, matched);
                }
            }
            for (t = targets.first, i = 0; t && !t->settled && i < least;
                 t = t->next, i++)
                if (t->e.cells && (i < l->n || l->more)) {
                    const item *later;
                    set_t rest = 0;
                    U32 k;
                    atom a;
                    /* ($x, $x) = ...: the second one wins */
                    bool again = FALSE;
                    for (later = t->next; later; later = later->next)
                        rest = both(aTHX_ r, rest, later->e.cells);
                    EACH (r, t->e.cells, k, a)
                        if (has_atom(r, rest, a))
                            again = TRUE;
                    if (again)
                        break;
                    const entry e =
                        i < l->n ? l->at[i] : l->rest[(i - l->n) & 1];
                    write_listed(aTHX_ r, s, t,
                                 m && m->pat->all && least > 1 && !other
                                     ? captured(aTHX_ r, s, i + 1)
                                     : e.v);
                    write_item(aTHX_ r, *no, t, of_type(UNDEF));
                }
            return;
        }
        default:
            break;
        }
    is = op(aTHX_ r, s, o);
    v = s->dead ? NOTHING_YET : scalar_of(aTHX_ r, s, is);
    fork_on(aTHX_ r, s, no, is,
            is_defined ? limit(aTHX_ r, v, ~(type_t)UNDEFS)
                       : that_is(aTHX_ r, v, TRUE, o->in_value),
            is_defined ? limit(aTHX_ r, v, UNDEFS)
                       : that_is(aTHX_ r, v, FALSE, o->in_value),
            if_yes, if_no);
}

/* Two ways meet in s, which is the first of them. */
static items
ways_meet(pTHX_ rhei *r, state *s, state *other, items gave, items other_gave)
{
    state *ways[2];
    items both_gave[2];
    ways[0] = copy_state(aTHX_ r, s);
    ways[1] = copy_state(aTHX_ r, other);
    both_gave[0] = gave;
    both_gave[1] = other_gave;
    meet(aTHX_ r, &s, other);
    return one_of(aTHX_ r, ways, both_gave, 2);
}

/* a && b, a || b, a // b, and with an assignment: b is run where the test asks
 * for it. */
static items
logic(pTHX_ rhei *r, state *s, op_t *o)
{
    const bool is_and = o->type == OP_AND || o->type == OP_ANDASSIGN;
    const bool is_assign = o->type == OP_ANDASSIGN || o->type == OP_ORASSIGN
                           || o->type == OP_DORASSIGN;
    op_t *a = o->first, *b = a->sibling;
    items if_yes, if_no, gave;
    state *no, *run, *skip;
    if (is_assign) {
        items is;
        value_t v;
        if (!b || b->type != OP_SASSIGN || !b->first || b->first->sibling
            || !is_target(a) || a->private & OPpLVAL_INTRO) {
            no_rule(aTHX_ r, o);
            return NOTHING;
        }
        is = target_of(aTHX_ r, s, a);
        if (s->dead || r->gave_up)
            return NOTHING;
        v = scalar_of(aTHX_ r, s, is);
        fork_on(aTHX_ r, s, &no, is,
                o->type == OP_DORASSIGN ? limit(aTHX_ r, v, ~(type_t)UNDEFS)
                                        : that_is(aTHX_ r, v, TRUE, FALSE),
                o->type == OP_DORASSIGN ? limit(aTHX_ r, v, UNDEFS)
                                        : that_is(aTHX_ r, v, FALSE, FALSE),
                &if_yes, &if_no);
        run = is_and ? s : no;
        skip = is_and ? no : s;
        if (!run->dead) {
            pin p;
            items b_is;
            HOLD(r, p, &is, 1);
            b_is = op(aTHX_ r, run, b->first);
            LET_GO(r, p);
            if (!run->dead) {
                write_item(aTHX_ r, run, is.last,
                           scalar_of(aTHX_ r, run, b_is));
                gave = cells_at(aTHX_ r, is.last->e.cells, is.last->path,
                                is.last->via);
            }
            else
                gave = NOTHING;
        }
        else
            gave = NOTHING;
    }
    else {
        test(aTHX_ r, s, a, o->type == OP_DOR, &no, &if_yes, &if_no);
        run = is_and ? s : no;
        skip = is_and ? no : s;
        gave = op(aTHX_ r, run, b);
    }
    return is_and ? ways_meet(aTHX_ r, s, skip, gave, if_no)
                  : ways_meet(aTHX_ r, s, run, if_yes, gave);
}

static items
choose(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *a = o->first, *b = a->sibling;
    items if_yes, if_no;
    state *no;
    test(aTHX_ r, s, a, FALSE, &no, &if_yes, &if_no);
    if_yes = op(aTHX_ r, s, b);
    if_no = op(aTHX_ r, no, b->sibling);
    return ways_meet(aTHX_ r, s, no, if_yes, if_no);
}

/* -- loops */

static bool
has_unstack(const op_t *body) /* the body of a loop ends in one, and that of a
                                 bare block does not */
{
    const op_t *k;
    if (!body || body->type != OP_LINESEQ)
        return FALSE;
    for (k = body->first; k && k->sibling; k = k->sibling)
        NOOP;
    return k && k->type == OP_UNSTACK;
}

/* What a foreach goes over: some items, or an array, which is read again each
 * time. */
typedef struct {
    const op_t *enter;
    items over;
    items array;
    bool is_indexed;
} rounds;

/* The variables of a foreach get their next items. */
static void
next_items(pTHX_ rhei *r, state *s, const rounds *each)
{
    const op_t *enter = each->enter;
    const U32 n = 1 + (U32)enter->nmore;
    const list_t *l = list_of(
        aTHX_ r, each->array.first
                     ? elements_of(aTHX_ r, s, each->array.first->e.cells)
                     : each->over);
    U32 v, i;
    for (v = 0; v < n; v++) {
        const int var = v ? enter->more[v - 1] : enter->var;
        entry e = NO_ENTRY;
        set_t cells;
        /* builtin::indexed */
        if (each->is_indexed)
            e = v ? list_any(aTHX_ r, l) : entry_of(of_type(INT));
        else
            for (i = 0; i < l->n; i++)
                if (i % n == v)
                    e = join_entries(aTHX_ r, &e, &l->at[i]);
        for (i = 0; i < 2 && l->more && !each->is_indexed; i++)
            if (n != 2 || l->parity == 3 || ((l->n + i) & 1) == v)
                e = join_entries(aTHX_ r, &e, &l->rest[i]);
        if (v && !each->is_indexed && !(n == 2 && l->parity == 1)
            && !(!l->more && l->n == l->always && l->n % n == 0)) {
            /* the last round may have too few */
            const entry none = entry_of(of_type(UNDEF));
            e = join_entries(aTHX_ r, &e, &none);
        }
        cells = alias_of(aTHX_ r, s, &e, enter, v, FALSE);
        put_name(aTHX_ r, s, r->vars[var].key, cells);
    }
}

/* Goes round until nothing changes. s is the state before the loop, and then
 * after it. cond is NULL if there is none. each: what a foreach goes over, or
 * NULL if it is another loop. may_skip: it may have no item. gave: what a bare
 * block gives, if nothing leaves it early. */
static void
go_round(pTHX_ rhei *r, state *s, frame *f, op_t *cond, bool is_until,
         op_t *body, const rounds *each, bool may_skip, items *gave)
{
    const bool is_loop = has_unstack(body);
    state *top = copy_state(aTHX_ r, s), *in = NULL;
    bool grew, left = FALSE, fell = FALSE;
    if (each && may_skip)
        meet(aTHX_ r, &f->last, s);
    do {
        state *turn = copy_state(aTHX_ r, top);
        grew = FALSE;
        if (each)
            next_items(aTHX_ r, turn, each);
        else if (cond) {
            state *no;
            items if_yes, if_no;
            test(aTHX_ r, turn, cond, FALSE, &no, &if_yes, &if_no);
            if (is_until) {
                state *swap = turn;
                turn = no;
                no = swap;
            }
            leave_to(aTHX_ r, f, &f->last, no);
        }
        grew |= meet_again(aTHX_ r, &in, turn);
        turn = in ? copy_state(aTHX_ r, in) : dead_state(aTHX_ r);
        /* a block, and then what `next` goes to */
        if (body->type == OP_LINESEQ && body->first
            && !IS_STATEMENT(body->first)) {
            op(aTHX_ r, turn, body->first);
            unwind(aTHX_ r, turn, f->depth);
            meet(aTHX_ r, &turn, f->next);
            block_of(aTHX_ r, turn, body->first->sibling, SCOPE_OF_NAMES);
        }
        else {
            const items is =
                body->type == OP_LINESEQ
                    ? block_of(aTHX_ r, turn, body->first, SCOPE_OF_NAMES)
                    : op(aTHX_ r, turn, body);
            if (!is_loop)
                *gave = turn->dead
                                || (left = left || f->next || f->redo
                                           || (f->last && !fell))
                            ? anything(aTHX_ r)
                        : !is.first
                            ? NOTHING
                            : a_list(aTHX_ r, read_list(aTHX_ r, turn, is));
            unwind(aTHX_ r, turn, f->depth);
            meet(aTHX_ r, &turn, f->next);
        }
        grew |= meet_again(aTHX_ r, &in, f->redo);
        if (is_loop)
            grew |= meet_again(aTHX_ r, &top, turn);
        if (!is_loop || each) {
            meet(aTHX_ r, &f->last, turn);
            fell = TRUE;
        }
    } while (grew && !r->gave_up);
    if (f->last)
        *s = *f->last;
    else
        s->dead = TRUE;
}

/* A test and a body, if that is what o is: null(and(test, body)), or `or` for
 * an until */
static op_t *
loop_test(op_t *o)
{
    op_t *l = o && o->type == OP_NULL && !o->was ? o->first : o;
    return l && (l->type == OP_AND || l->type == OP_OR) && l->first
                   && has_unstack(l->first->sibling)
               ? l
               : NULL;
}

/* Reads the head of a foreach. FALSE: there is nothing to go over. */
static bool
over_what(pTHX_ rhei *r, state *s, op_t *enter, rounds *each, bool *may_skip)
{
    op_t *k = enter->first, *one = NULL;
    int i;
    each->enter = enter;
    each->is_indexed = FALSE;
    each->over = each->array = NOTHING;
    *may_skip = TRUE;
    while (k && (k->type != OP_NULL || k->was != OP_LIST))
        k = k->sibling;
    if (!k || enter->var < 0) {
        no_rule(aTHX_ r, enter);
        return FALSE;
    }
    for (i = -1; i < enter->nmore; i++) {
        const int var = i < 0 ? enter->var : enter->more[i];
        if (var < 0) {
            no_rule(aTHX_ r, enter);
            return FALSE;
        }
        if (r->vars[var].perls) {
            give_up(aTHX_ r, "a foreach with %s", r->vars[var].name);
            return FALSE;
        }
    }
    for (one = k->first; one && one->type == OP_PUSHMARK; one = one->sibling)
        NOOP;
    /* a range. (One array is stacked too) */
    if (enter->flags & OPf_STACKED && one && one->sibling) {
        const items is = all_of(aTHX_ r, s, k->first);
        if (s->dead)
            return FALSE;
        all_converted(aTHX_ r, s, is);
        /* 'a' .. 'e' */
        each->over =
            value(aTHX_ r, of_list(aTHX_ r, s, read_list(aTHX_ r, s, is))
                                   & ~(WHOLE | FLOAT)
                               ? INT | STR
                               : INT);
        may_die(aTHX_ r, s); /* its ends may be too large */
        if (one->type == OP_CONST && one->sibling->type == OP_CONST
            && one->constant.type == (INT | LISTED)
            && one->sibling->constant.type == (INT | LISTED)) {
            const NV
                from = SvNV(r->atoms[r->sets[one->constant.set].at[0]].text),
                to = SvNV(
                    r->atoms[r->sets[one->sibling->constant.set].at[0]].text);
            if (from > to)
                return FALSE;
            *may_skip = FALSE;
        }
        return TRUE;
    }
    if (one && !one->sibling
        && (one->type == OP_PADAV || one->type == OP_RV2AV)) {
        list_t *l;
        each->array = holders(aTHX_ r, s, one);
        if (s->dead || r->gave_up)
            return FALSE;
        l = list_of(aTHX_ r,
                    elements_of(aTHX_ r, s, each->array.first->e.cells));
        *may_skip = !l->always;
        return l->n || l->more;
    }
    each->over = op(aTHX_ r, s, k);
    if (s->dead)
        return FALSE;
    {
        list_t *l = list_of(aTHX_ r, each->over);
        U32 which = 0;
        *may_skip = !l->always;
        if (!l->n && !l->more)
            return FALSE;
        /* each value has a cell from now on */
        for (i = 0; i < (int)l->n + 2; i++) {
            entry *e = i < (int)l->n ? &l->at[i] : &l->rest[i - l->n];
            if (e->cells || e->v.type)
                *e = entry_at(
                    alias_of(aTHX_ r, s, e, enter, 8 + which++, i >= l->n));
        }
        each->over = a_list(aTHX_ r, l);
    }
    return TRUE;
}

static items
loop(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *enter = o->first, *rest = enter ? enter->sibling : NULL,
         *l = loop_test(rest);
    int depth;
    bool may_skip = FALSE;
    const bool is_foreach = enter && enter->type == OP_ENTERITER;
    const knowledge known = known_now(r, s);
    rounds each;
    frame f;
    pin p, q;
    items gave = anything(aTHX_ r);
    if (!rest) {
        no_rule(aTHX_ r, o);
        return NOTHING;
    }
    Zero(&f, 1, frame);
    f.kind = IN_LOOP;
    f.label = r->label;
    if (is_foreach) {
        int i;
        if (!l) {
            no_rule(aTHX_ r, enter);
            return NOTHING;
        }
        if (l->first->type == OP_ITER
            && l->first->private & OPpITER_REFALIAS) {
            give_up(aTHX_ r, "a foreach that aliases by reference");
            return NOTHING;
        }
        if (!over_what(aTHX_ r, s, enter, &each, &may_skip))
            return s->dead ? NOTHING : anything(aTHX_ r);
        each.is_indexed =
            l->first->type == OP_ITER && l->first->private & OPpITER_INDEXED;
        /* (a `local` in the list lasts longer) */
        depth = DEPTH(s);
        if (o->has_match)
            keep_name(aTHX_ r, s, MATCHED);
        for (i = -1; i < enter->nmore; i++)
            keep_name(aTHX_ r, s,
                      r->vars[i < 0 ? enter->var : enter->more[i]].key);
        HOLD(r, p, &each.over, 1);
        HOLD(r, q, &each.array, 1);
    }
    else if (enter->type != OP_ENTERLOOP) {
        no_rule(aTHX_ r, enter);
        return NOTHING;
    }
    if (!is_foreach) {
        depth = DEPTH(s);
        if (o->has_match)
            keep_name(aTHX_ r, s, MATCHED);
    }
    f.matched = o->has_match ? name_now(r, s, MATCHED) : 0;
    f.up = r->frame;
    f.depth = DEPTH(s);
    r->frame = &f;
    go_round(aTHX_ r, s, &f, l && !is_foreach ? l->first : NULL,
             l && l->type == OP_OR, l ? l->first->sibling : rest,
             is_foreach ? &each : NULL, may_skip, &gave);
    r->frame = f.up;
    if (is_foreach) {
        LET_GO(r, q);
        LET_GO(r, p);
    }
    unwind(aTHX_ r, s, depth);
    if (o->has_match)
        known_still(aTHX_ r, s, &known);
    return s->dead ? NOTHING : gave;
}

/* A statement with `while` or `until` after it is a loop, but `last` does not
 * leave it. With a do block the body comes first. */
static items
modifier(pTHX_ rhei *r, state *s, op_t *l, bool body_first)
{
    state *before, *after = NULL;
    bool grew;
    if (body_first)
        block_of(aTHX_ r, s, l->first->sibling->first, SCOPE_OF_NAMES);
    before = copy_state(aTHX_ r, s);
    do {
        state *turn = copy_state(aTHX_ r, before), *no;
        items if_yes, if_no;
        test(aTHX_ r, turn, l->first, FALSE, &no, &if_yes, &if_no);
        if (l->type == OP_OR) {
            state *swap = turn;
            turn = no;
            no = swap;
        }
        meet(aTHX_ r, &after, no);
        meet(aTHX_ r, &turn, before);
        block_of(aTHX_ r, turn, l->first->sibling->first, SCOPE_OF_NAMES);
        grew = meet_again(aTHX_ r, &before, turn);
    } while (grew && !r->gave_up);
    if (!after) {
        s->dead = TRUE;
        return NOTHING;
    }
    *s = *after;
    return anything(aTHX_ r);
}

static atom code_of(pTHX_ rhei *r, const sub_t *sub);
static atom code_for(pTHX_ rhei *r, const CV *cv, const sub_t *sub);

/* A block that runs once for each item: of a map, a grep or a sort. names:
 * they lead to the items while it runs. Gives what the block gave. is_test:
 * the state in *yes is where it held. */
static void leave_with(pTHX_ rhei *r, frame *f, state *s, items is);
static items given_by(pTHX_ rhei *r, const frame *f, int want);

static void
run_for_each(pTHX_ rhei *r, state *s, op_t *block, atom by, const int *names,
             int n, items over, entry one, const op_t *o, state **yes,
             list_t **gave)
{
    state *top = copy_state(aTHX_ r, s);
    const int depth = DEPTH(s);
    bool grew;
    items held[2];
    pin p;
    int i;
    held[0] = over;
    held[1] = NOTHING;
    HOLD(r, p, held, 2);
    if (by && r->sub_at[r->atoms[by].b]->by_args)
        n = 0;
    for (i = 0; i < n; i++)
        keep_name(aTHX_ r, top, r->vars[names[i]].key);
    do {
        state *turn = copy_state(aTHX_ r, top), *no;
        items if_yes, if_no;
        const list_t *l = list_of(aTHX_ r, held[0]);
        one = list_any(aTHX_ r, l);
        if (block->has_match)
            keep_name(aTHX_ r, turn, MATCHED);
        for (i = 0; i < n; i++)
            put_name(aTHX_ r, turn, r->vars[names[i]].key,
                     alias_of(aTHX_ r, turn, &one, o, 0, FALSE));
        if (yes) {
            test(aTHX_ r, turn, block, FALSE, &no, &if_yes, &if_no);
            meet(aTHX_ r, yes, turn);
            meet(aTHX_ r, &turn, no);
        }
        else {
            items is = NOTHING;
            if (by && !n) {
                const set_t cells = alias_of(aTHX_ r, turn, &one, o, 0, FALSE);
                append(&is, cells_at(aTHX_ r, cells, 0, 0));
                append(&is, cells_at(aTHX_ r, cells, 0, 0));
            }
            /* `return` ends the block alone */
            if (o->type == OP_SORT && !by) {
                const int want = r->want;
                frame f;
                Zero(&f, 1, frame);
                f.kind = SORT;
                f.up = r->frame;
                f.depth = DEPTH(turn);
                r->frame = &f;
                r->want = G_VOID; /* (so says wantarray there) */
                is = op(aTHX_ r, turn, block);
                leave_with(aTHX_ r, &f, turn, is);
                r->frame = f.up;
                r->want = want;
                if (f.out)
                    *turn = *f.out;
                is = given_by(aTHX_ r, &f, G_SCALAR);
            }
            else
                is = by ? call_sub(aTHX_ r, turn, by, n ? NULL : &is, o,
                                   G_SCALAR)
                        : op(aTHX_ r, turn, block);
            if (!turn->dead) {
                /* map gives copies */
                list_t *all = read_list(aTHX_ r, turn, is);
                *gave = *gave ? list_join(aTHX_ r, *gave, all) : all;
                held[1] = a_list(aTHX_ r, *gave);
            }
        }
        unwind(aTHX_ r, turn, depth + n);
        grew = meet_again(aTHX_ r, &top, turn);
        if (held[1].first)
            *gave = held[1].first->list;
    } while (grew && !r->gave_up);
    *s = *top;
    unwind(aTHX_ r, s, depth);
    LET_GO(r, p);
}

/* grep and map: a block or an expression, and the list */
/* Each value has a cell from now on. */
static void
give_cells(pTHX_ rhei *r, state *s, list_t *l, const op_t *o)
{
    U32 i;
    for (i = 0; i < l->n + 2; i++) {
        entry *e = i < l->n ? &l->at[i] : &l->rest[i - l->n];
        if (e->cells || e->v.type)
            *e = entry_at(alias_of(aTHX_ r, s, e, o, 8 + i, i >= l->n));
    }
}

static items
map_or_grep(pTHX_ rhei *r, state *s, op_t *o)
{
    const bool is_any = o->type == OP_ANYWHILE,
               is_grep = o->type == OP_GREPWHILE;
    op_t *start = o->first,
         *block = start && start->first ? start->first->sibling : NULL;
    const int want = is_any ? G_SCALAR : want_of(r, o);
    items over;
    list_t *l, *gave = NULL;
    state *yes = NULL;
    entry one = NO_ENTRY;
    U32 i;
    if (!block || start->sibling) {
        no_rule(aTHX_ r, o);
        return NOTHING;
    }
    over = all_of(aTHX_ r, s, block->sibling);
    if (s->dead)
        return NOTHING;
    l = list_of(aTHX_ r, over);
    if (is_any && !l->n && !l->more)
        return value(aTHX_ r, BOOL_);
    if (!l->n && !l->more)
        return want == G_LIST ? NOTHING
                              : one_value(aTHX_ r, number_value(aTHX_ r, 0));
    lead(aTHX_ r, s, r->topic);
    give_cells(aTHX_ r, s, l, o);
    over = a_list(aTHX_ r, l);
    run_for_each(aTHX_ r, s, block, 0, &r->topic, 1, over, one, o,
                 is_grep ? &yes : NULL, &gave);
    if (s->dead)
        return NOTHING;
    if (want != G_LIST)
        return value(aTHX_ r, is_any ? BOOL_ : INT);
    if (is_grep) {
        item topic;
        const fact *f;
        if (!yes || yes->dead)
            return NOTHING;
        one = list_any(aTHX_ r, list_of(aTHX_ r, over));
        Zero(&topic, 1, item);
        topic.path = r->vars[r->topic].key;
        topic.e.cells = one.cells;
        f = fact_of(aTHX_ r, yes, &topic);
        if (f) {
            one.v = f->v;
            one.fixed = TRUE;
        }
        else if (r->sets[one.cells].n == 1) {
            one.v = contents(aTHX_ r, yes, one.cells);
            one.fixed = TRUE;
        }
        return any_number(aTHX_ r, one);
    }
    if (!gave || (!gave->n && !gave->more))
        return NOTHING;
    if (gave->parity != 1)
        return any_number(aTHX_ r, list_any(aTHX_ r, gave));
    { /* pairs, so keys stay keys */
        list_t *all = new_list(aTHX_ r);
        all->more = TRUE;
        for (i = 0; i < gave->n; i++)
            all->rest[i & 1] =
                join_entries(aTHX_ r, &all->rest[i & 1], &gave->at[i]);
        for (i = 0; i < 2 && gave->more; i++)
            all->rest[(gave->n + i) & 1] = join_entries(
                aTHX_ r, &all->rest[(gave->n + i) & 1], &gave->rest[i]);
        return a_list(aTHX_ r, all);
    }
}

static items
sort_list(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *k = o->first ? o->first->sibling : NULL, *block = NULL;
    atom by = 0;
    items over;
    list_t *l;
    entry one;
    U32 i;
    if (o->flags & OPf_STACKED) {
        block = k;
        k = k->sibling;
        if (!(o->flags & OPf_SPECIAL)) {
            CV *cv = o->callee ? GvCV((GV *)o->callee) : NULL;
            const sub_t *sub = find_sub(r, cv);
            if (o->callee && changed_sub(aTHX_ r, s, o->callee)) {
                give_up(aTHX_ r, "sort with a sub that is not known");
                return NOTHING;
            }
            if (sub)
                by = code_for(aTHX_ r, cv, sub);
            else if (!cv) {
                items is = op(aTHX_ r, s, block);
                value_t fits;
                set_t code;
                if (s->dead)
                    return NOTHING;
                code = led_to(aTHX_ r, scalar_of(aTHX_ r, s, is), CODE, &fits);
                if (r->sets[code].n == 1 && !has_atom(r, code, WORLD))
                    by = r->sets[code].at[0];
            }
            if (!by) {
                give_up(aTHX_ r, "sort with a sub that is not known");
                return NOTHING;
            }
            may_die(aTHX_ r, s);
        }
    }
    over = all_of(aTHX_ r, s, k);
    if (s->dead)
        return NOTHING;
    /* perl does not sort then */
    if (want_of(r, o) == G_SCALAR)
        return value(aTHX_ r, UNDEF);
    l = list_of(aTHX_ r, over);
    if (!l->n && !l->more)
        return NOTHING;
    one = list_any(aTHX_ r, l);
    if (block) {
        if (l->n > 1 || l->more) {
            list_t *gave = NULL;
            for (i = 0; i < l->n + 2; i++) {
                entry *e = i < l->n ? &l->at[i] : &l->rest[i - l->n];
                if (e->cells || e->v.type)
                    *e =
                        entry_at(alias_of(aTHX_ r, s, e, o, 8 + i, i >= l->n));
            }
            over = a_list(aTHX_ r, l);
            run_for_each(aTHX_ r, s, block, by, o->more, 2, over, one, o, NULL,
                         &gave);
            if (s->dead)
                return NOTHING;
            if (gave)
                takes(block, o, of_list(aTHX_ r, s, gave), NOT_A_NUMBER,
                      MAYBE_NUMBER);
            one = list_any(aTHX_ r, l);
        }
    }
    else if (k && (l->n > 1 || l->more)) {
        const bool is_number =
            cBOOL(o->private & (OPpSORT_NUMERIC | OPpSORT_INTEGER));
        l = read_list(aTHX_ r, s, over);
        if (is_number)
            all_converted(aTHX_ r, s, over);
        for (; k; k = k->sibling)
            takes(k, o, of_list(aTHX_ r, s, l) | MAYBE_NONE(l),
                  is_number ? NOT_A_NUMBER : NOT_A_STRING,
                  is_number ? MAYBE_NUMBER : MAYBE_STRING);
    }
    { /* as many, in any order */
        list_t *all = new_list(aTHX_ r);
        *all = *l;
        for (i = 0; i < all->n; i++)
            all->at[i] = one;
        if (all->more)
            all->rest[0] = all->rest[1] = one;
        return a_list(aTHX_ r, all);
    }
}

/* -- ways out */

/* A return, or the end of a sub or an eval. The values are read before the
 * scopes inside are left. */
static void
leave_with(pTHX_ rhei *r, frame *f, state *s, items is)
{
    if (s->dead)
        return;
    if (f->places) {
        list_t *l = list_of(aTHX_ r, is);
        if (r->want != G_LIST) {
            const item *last = is.last;
            l = new_list(aTHX_ r);
            list_push(aTHX_ r, l,
                      last && last->kind == ONE
                          ? last->e
                          : entry_of(scalar_of(aTHX_ r, s, is)));
        }
        f->list = list_join(aTHX_ r, f->list ? f->list : l, l);
    }
    else if (r->want == G_LIST) {
        list_t *l = read_list(aTHX_ r, s, is);
        f->list = f->list ? list_join(aTHX_ r, f->list, l) : l;
    }
    else
        f->scalar = join(aTHX_ r, f->scalar, scalar_of(aTHX_ r, s, is));
    f->gives = TRUE;
    {
        const items held =
            f->list ? a_list(aTHX_ r, f->list) : one_value(aTHX_ r, f->scalar);
        pin p;
        HOLD(r, p, &held, 1);
        leave_to(aTHX_ r, f, &f->out, s);
        LET_GO(r, p);
        if (f->list)
            f->list = held.first->list;
        else
            f->scalar = held.first->e.v;
    }
    s->dead = TRUE;
}

static items
given_by(pTHX_ rhei *r, const frame *f, int want)
{
    if (!f->gives || want == G_VOID)
        return NOTHING;
    if (f->places && want != G_LIST) {
        items is = NOTHING;
        add_item(aTHX_ r, &is)->e = list_at(aTHX_ r, f->list, 0);
        return is;
    }
    if (want == G_LIST)
        return f->list->n || f->list->more ? a_list(aTHX_ r, f->list)
                                           : NOTHING;
    return one_value(aTHX_ r, f->scalar);
}

static file *file_of(pTHX_ rhei *r, SV *name, int want, HV *new_in);
static items read_file(pTHX_ rhei *r, state *s, op_t *o, op_t *k);
static items run_file(pTHX_ rhei *r, state *s, op_t *o, file *f, int want);

/* of: the file that a `do` reads, or NULL */
static items
eval_block(pTHX_ rhei *r, state *s, op_t *o, file *of)
{
    const int was = r->want, want = want_of(r, o), depth = DEPTH(s);
    items is;
    frame f;
    pin p;
    if (o->has_match)
        keep_name(aTHX_ r, s, MATCHED);
    Zero(&f, 1, frame);
    f.kind = EVAL;
    f.up = r->frame;
    f.depth = DEPTH(s);
    r->frame = &f;
    r->want = want;
    r->catching++;
    is = of ? run_file(aTHX_ r, s, o, of, want)
            : statements(aTHX_ r, s, o->first);
    leave_with(aTHX_ r, &f, s, is);
    r->catching--;
    r->want = was;
    r->frame = f.up;
    meet(aTHX_ r, &s, f.out);
    meet(aTHX_ r, &s, f.dies);
    if (s->dead)
        return NOTHING;
    if (f.dies) {
        if (want == G_LIST)
            f.list = f.list ? list_join(aTHX_ r, f.list, new_list(aTHX_ r))
                            : new_list(aTHX_ r);
        else
            f.scalar = with_type(aTHX_ r, f.scalar, UNDEF);
        f.gives = TRUE;
    }
    is = given_by(aTHX_ r, &f, want);
    HOLD(r, p, &is, 1);
    unwind(aTHX_ r, s, depth);
    LET_GO(r, p);
    return is;
}

/* last, next, redo and return go to a frame of the same sub. */
static items
jump(pTHX_ rhei *r, state *s, op_t *o)
{
    frame *f = r->frame;
    items is = NOTHING;
    /* perl first gives back what `local` hid */
    if (o->is_goto) {
        const undo *u;
        int i;
        while (f->kind == IN_LOOP)
            f = f->up;
        if (f->kind != SUB) {
            give_up(aTHX_ r, "goto out of an eval or a block of its own");
            return NOTHING;
        }
        for (u = s->undo; u && u->depth > f->depth; u = u->next) {
            bool is_local = u->block || !u->name;
            for (i = 0; i < r->nvars; i++)
                if (r->vars[i].gv && r->vars[i].key == u->name && i != r->args)
                    is_local = TRUE;
            if (is_local) {
                give_up(aTHX_ r, "goto &sub after local");
                return NOTHING;
            }
        }
        /* and forgets what the sub matched */
        put_name(aTHX_ r, s, MATCHED, f->matched);
        f = r->frame;
    }
    if (o->type == OP_RETURN) {
        is = all_of(aTHX_ r, s, o->first);
        if (r->want != G_LIST && is.last && is.last->kind == ONE)
            is.first = is.last;
        while (f->kind == IN_LOOP || f->is_try)
            f = f->up;
        if (f->kind == DEFER)
            give_up(aTHX_ r, "return leaves the defer block");
        else
            leave_with(aTHX_ r, f, s, is);
    }
    else {
        if (o->flags & (OPf_STACKED | OPf_KIDS)) {
            give_up(aTHX_ r, "no rule for %s with a name that is computed",
                    PL_op_name[o->type]);
            return NOTHING;
        }
        if (f->kind == EVAL && !f->is_try && r->fatal)
            may_die(aTHX_ r, s);
        while (f->kind == EVAL
               || (f->kind == IN_LOOP && o->label
                   && (!f->label || strNE(f->label, o->label))))
            f = f->up;
        /* perl finds no loop there */
        if (f->kind == SORT)
            may_die(aTHX_ r, s);
        else if (f->kind != IN_LOOP)
            give_up(aTHX_ r, "%s leaves the %s", PL_op_name[o->type],
                    f->kind == SUB ? "sub" : "defer block");
        else {
            state *out = NULL;
            leave_to(aTHX_ r, f, &out, s);
            if (out && !r->gave_up) {
                if (f->matched && o->type != OP_LAST)
                    put_name(aTHX_ r, out, MATCHED, f->matched);
                meet(aTHX_ r,
                     o->type == OP_LAST   ? &f->last
                     : o->type == OP_NEXT ? &f->next
                                          : &f->redo,
                     out);
            }
        }
    }
    s->dead = TRUE;
    return NOTHING;
}

/* ---- calls */

#define IS_HANDED(r, a) \
    ((a) < (r)->handed_size && (r)->handed[a] - (r)->hand_turn <= 1)

#define DEEPEST_CALL 200
/* A program that takes this much work is a large one, where sooner is better:
 * a sub that shares is not read again for what it cannot reach. */
#define LARGE_WORK (MOST_WORK >> 8)
#define TIMES_IF_LARGE 12
#ifndef MOST_TIMES /* (perl Makefile.PL DEFINE=-DMOST_TIMES=0 tests the \
                      sharing) */
#define MOST_TIMES \
    40 /* a sub is read for one call, before its calls share a state */
#endif

static atom
code_of(pTHX_ rhei *r, const sub_t *sub)
{
    return atom_by(aTHX_ r, BY_SUB, CODE, sub->index, sub->index);
}

/* What stands for a sub that was there when the program started. */
static atom
code_for(pTHX_ rhei *r, const CV *cv, const sub_t *sub)
{
    SV **known = CvCLONED(cv)
                     ? hv_fetch(r->data_at, (const char *)&cv, sizeof(cv), 0)
                     : NULL;
    return known && SvUVX(*known) ? (atom)SvUVX(*known)
                                  : code_of(aTHX_ r, sub);
}

static op_t *
first_of(const sub_t *sub)
{
    /* (leavesub, and the leave around the main program, are scopes that end
     * with the sub) */
    return sub->tree->type == OP_LEAVESUB && sub->tree->first
                   && sub->tree->first->type == OP_LINESEQ
               ? sub->tree->first->first
               : sub->tree->first;
}

/* What is held further out stays in use, though the state that the inner call
 * shares does not say so. */
static void
hold_outside(pTHX_ rhei *r, state *s, const run *of, const sub_t *sub)
{
    set_t kept;
    pile all;
    const undo *u;
    pin *p;
    int i;
    new_walk(r);
    pile_start(&all);
    walk_to(aTHX_ r, &all, name_now(r, s, KEPT));
    for (i = 0; i < sub->nowns; i++)
        walk_to(aTHX_ r, &all, name_now(r, s, r->vars[sub->owns[i]].key));
    for (u = s->undo; u && u != of->base; u = u->next)
        walk_to(aTHX_ r, &all, u->was);
    for (p = r->pins; p && p != of->pins; p = p->up)
        for (i = 0; i < p->n; i++) {
            item *it;
            for (it = p->is[i].first; it; it = it->next) {
                U32 k;
                if (it->pairs) {
                    walk_to(aTHX_ r, &all, it->pairs->rest);
                    for (k = 0; k < it->pairs->n; k++)
                        walk_to(aTHX_ r, &all, it->pairs->at[k].cells);
                    if (it->settled)
                        for (k = 0; k <= it->pairs->n; k++)
                            walk_to(aTHX_ r, &all,
                                     texts_only(aTHX_ r, it->settled[k].set,
                                                FALSE));
                }
                if (it->list)
                    for (k = 0; k < it->list->n + 2; k++) {
                        entry *e = k < it->list->n
                                       ? &it->list->at[k]
                                       : &it->list->rest[k - it->list->n];
                        walk_to(aTHX_ r, &all, e->cells);
                        walk_to(aTHX_ r, &all,
                                 texts_only(aTHX_ r, e->v.set, FALSE));
                        e->cells = blur(aTHX_ r, e->cells);
                        e->v.set = blur(aTHX_ r, e->v.set);
                    }
                walk_to(aTHX_ r, &all, it->e.cells);
                walk_to(aTHX_ r, &all,
                         texts_only(aTHX_ r, it->e.v.set, FALSE));
                it->e.cells = blur(aTHX_ r, it->e.cells);
                it->e.v.set = blur(aTHX_ r, it->e.v.set);
                if (it->pairs) {
                    shape *new = new_shape(aTHX_ r, it->pairs->n);
                    new->rest = blur(aTHX_ r, it->pairs->rest);
                    for (k = 0; k < new->n; k++) {
                        new->at[k] = it->pairs->at[k];
                        new->at[k].cells = blur(aTHX_ r, new->at[k].cells);
                    }
                    it->pairs = new;
                    if (it->settled)
                        for (k = 0; k <= new->n; k++)
                            it->settled[k].set =
                                blur(aTHX_ r, it->settled[k].set);
                }
                it->holder = 0;
            }
        }
    kept = pile_done(aTHX_ r, &all);
    mark_taken(r, kept);
    put_name(aTHX_ r, s, KEPT, kept);
}

static undo *
blurred(pTHX_ rhei *r, undo *u, const undo *base)
{
    undo *to;
    if (!u || u == base)
        return u;
    to = TAKE(&r->scratch, 1, undo);
    *to = *u;
    to->next = blurred(aTHX_ r, u->next, base);
    to->was = blur(aTHX_ r, u->was);
    return to;
}

static void read_shared(pTHX_ rhei *r, sub_t *sub, run *of);

/* The variables that a sub names as its own lead where they led before the
 * call, but for how old the things are. */
/* what the variables of a sub led to */
typedef struct names_t {
    const sub_t *of;
    set_t *own;
    bool is_entered; /* the call may give them other things */
    struct names_t *next;
} names;

static void
name_again(pTHX_ rhei *r, state *s, const names *n)
{
    int i;
    for (; n; n = n->next)
        for (i = 0; n->is_entered && i < n->of->nowns; i++)
            put_name(aTHX_ r, s, r->vars[n->of->owns[i]].key,
                     blur(aTHX_ r, n->own[i]));
}

/* An inner call of the same sub makes its own variables, and those of this one
 * are the older ones from then on. */
static void
age_own(pTHX_ rhei *r, state *s, int var)
{
    const atom key = r->vars[var].key, own = r->vars[var].own,
               old = older(aTHX_ r, own);
    /* (its `my` must not write over them) */
    mark_taken(r, name_now(r, s, key));
    if (r->vars[var].seen || r->atoms[own].many
        || !has_atom(r, name_now(r, s, key), own) || !leaf_at(r, s, own))
        return;
    if (!in_use(aTHX_ r, s, old))
        lose_leaf(aTHX_ r, s, old);
    age(aTHX_ r, s, own);
}

/* -- what goes into a call that is read once for many. The rest of the state
 * stays outside, as it is: the sub has no way to it. */

/* The call may make this thing anew, so what it was gets older there. */
static bool
may_make(const rhei *r, const run *of, atom a)
{
    const atom_t *t = &r->atoms[a];
    while (IS_FOR(t) || t->how == BY_OLD || t->how == BY_PART)
        t = &r->atoms[t->a];
    if (t->how == BY_OP) {
        const sub_t *in = (INT2PTR(const op_t *, t->a))->in;
        return !in || of->enters[in->index] || in->is_inner;
    }
    if (t->how == BY_VAR) {
        const int owner = r->vars[t->a].owner;
        return !owner || of->enters[owner - 1]
               || r->sub_at[owner - 1]->is_inner;
    }
    return !(t->how == BY_SV || t->how == BY_TEXT);
}

/* Nothing that the call enters has this name. */
static bool
stays_out(const rhei *r, const run *of, atom name)
{
    const atom_t *t = &r->atoms[name];
    const var_t *v;
    if (name == KEPT)
        return TRUE;
    if (t->how != BY_VAR)
        return FALSE;
    v = &r->vars[t->a];
    return v->pad && v->owner && !v->seen && !v->perls && !v->twin
           && !of->enters[v->owner - 1]
           && !r->sub_at[v->owner - 1]->is_inner;
}

static void
walk_in(pTHX_ rhei *r, const state *s, const run *of, const node *n)
{
    if (!n)
        return;
    if (n->bit) {
        walk_in(aTHX_ r, s, of, n->kid[0]);
        walk_in(aTHX_ r, s, of, n->kid[1]);
    }
    else if (r->atoms[n->key].kind == NAME) {
        if (is_root(r, s, n->key) && !stays_out(r, of, n->key))
            walk_set(aTHX_ r, s, ((const leaf *)n)->v.set);
    }
    else if (n->key == WORLD || may_make(r, of, n->key))
        walk_set(aTHX_ r, s, just(aTHX_ r, n->key));
}

static bool
goes_in(const rhei *r, const state *s, const run *of, atom key)
{
    const atom_t *t = &r->atoms[key];
    if (t->kind != NAME)
        return r->seen[key] == r->epoch;
    if (t->how == BY_PART && r->atoms[t->a].kind == CODE
        && !is_root(r, s, key)) /* what a closure sees */
        return r->seen[t->a] == r->epoch;
    return !stays_out(r, of, key);
}

static const node *
kids_of(pTHX_ rhei *r, const node *n, const node *zero, const node *one)
{
    return zero == n->kid[0] && one == n->kid[1] ? n
           : !zero                               ? one
           : !one ? zero
                  : branch_of(aTHX_ r, n->bit, n->key, zero, one);
}

static const node *
part_in(pTHX_ rhei *r, const state *s, const run *of, const node *n)
{
    if (!n)
        return NULL;
    if (n->bit) {
        const node *zero = part_in(aTHX_ r, s, of, n->kid[0]),
                   *one = part_in(aTHX_ r, s, of, n->kid[1]);
        return kids_of(aTHX_ r, n, zero, one);
    }
    if (!goes_in(r, s, of, n->key))
        return NULL;
    r->handed[n->key] = r->hand_turn;
    return n;
}

static void
keep_set(pTHX_ rhei *r, pile *all, set_t set)
{
    U32 i;
    if (!first_walk(r, set))
        return;
    for (i = 0; i < r->sets[set].n; i++) {
        const atom a = r->sets[set].at[i];
        atom to = a;
        if (a == ABSENT || r->atoms[a].kind == TEXT
            || r->seen[a] == r->epoch)
            continue;
        r->seen[a] = r->epoch;
        while (!IS_HANDED(r, to) && IS_FOR(&r->atoms[to]))
            to = (atom)r->atoms[to].a;
        if (IS_HANDED(r, to))
            pile_on(aTHX_ all, &a, 1);
    }
}

/* What the rest leads to is still in use, whatever the call does. */
static void
keep_for(pTHX_ rhei *r, pile *all, const node *n)
{
    const leaf *l = (const leaf *)n;
    U32 i;
    if (!n)
        return;
    if (n->bit) {
        keep_for(aTHX_ r, all, n->kid[0]);
        keep_for(aTHX_ r, all, n->kid[1]);
        return;
    }
    if (IS_HANDED(r, n->key))
        return;
    keep_set(aTHX_ r, all, l->v.set);
    keep_set(aTHX_ r, all, l->bound);
    for (i = 0; l->shape && i <= l->shape->n; i++)
        keep_set(aTHX_ r, all,
                 i < l->shape->n ? l->shape->at[i].cells : l->shape->rest);
}

static const node *
hand_over(pTHX_ rhei *r, const state *s, const run *of)
{
    const node *in;
    leaf *kept;
    pile all;
    new_walk(r);
    if (r->handed_size < r->seen_size) {
        Renew(r->handed, r->seen_size, U32);
        Zero(r->handed + r->handed_size, r->seen_size - r->handed_size, U32);
        r->handed_size = r->seen_size;
    }
    r->hand_turn += 2;
    walk_in(aTHX_ r, s, of, s->map);
    in = part_in(aTHX_ r, s, of, s->map);
    new_walk(r);
    pile_start(&all);
    keep_for(aTHX_ r, &all, s->map);
    kept = new_leaf(aTHX_ r, NULL, KEPT);
    kept->v.set = pile_done(aTHX_ r, &all);
    return kept->v.set ? with_leaf(aTHX_ r, in, kept) : in;
}

/* The way back. If a thing got older in the call, what stayed outside may lead
 * to the older one. */
#define GOT_OLD(r, a) \
    ((a) < (r)->handed_size && (r)->handed[a] == (r)->hand_turn + 1)

/* What this was before it got older, or 0. */
static atom
younger(pTHX_ rhei *r, atom a)
{
    const atom_t t = r->atoms[a];
    atom of;
    if (t.how == BY_OLD)
        return (atom)t.a;
    if (t.how != BY_PART && !IS_FOR(&t))
        return 0;
    of = younger(aTHX_ r, (atom)t.a);
    return of ? atom_by(aTHX_ r, t.how, t.kind, of, t.b) : 0;
}

static set_t
set_after(pTHX_ rhei *r, UV mask, set_t set)
{
    U32 i;
    pile to;
    if (!(r->sets[set].mask & mask))
        return set;
    if (r->sets[set].aged_in == r->aging_turn)
        return r->sets[set].aged;
    pile_start(&to);
    for (i = 0; i < r->sets[set].n; i++) {
        const atom a = r->sets[set].at[i];
        const atom_t t = r->atoms[a];
        atom old = a;
        if (GOT_OLD(r, a))
            old = older(aTHX_ r, a);
        else if (IS_FOR(&t) && GOT_OLD(r, t.a)) {
            old = older(aTHX_ r, (atom)t.a);
            old = atom_by(aTHX_ r, t.how, t.kind, old, t.b);
        }
        if (old != a)
            pile_on(aTHX_ &to, &old, 1);
    }
    i = both(aTHX_ r, set, pile_done(aTHX_ r, &to));
    r->sets[set].aged = i;
    r->sets[set].aged_in = r->aging_turn;
    return i;
}

static const node *
outside_after(pTHX_ rhei *r, UV mask, const node *n)
{
    const leaf *l = (const leaf *)n;
    leaf new, *to;
    shape *copy = NULL;
    U32 i;
    if (!n || !(mask_of(r, n) & mask))
        return n;
    if (n->bit) {
        const node *zero = outside_after(aTHX_ r, mask, n->kid[0]),
                   *one = outside_after(aTHX_ r, mask, n->kid[1]);
        return kids_of(aTHX_ r, n, zero, one);
    }
    if (IS_HANDED(r, n->key))
        return n;
    new = *l;
    new.v.set = set_after(aTHX_ r, mask, l->v.set);
    new.bound = set_after(aTHX_ r, mask, l->bound);
    for (i = 0; l->shape && i <= l->shape->n; i++) {
        const set_t was =
            i < l->shape->n ? l->shape->at[i].cells : l->shape->rest;
        const set_t is = set_after(aTHX_ r, mask, was);
        if (is == was)
            continue;
        if (!copy) {
            copy = new_shape(aTHX_ r, l->shape->n);
            Copy(l->shape->at, copy->at, l->shape->n, part_t);
            copy->rest = l->shape->rest;
            new.shape = copy;
        }
        if (i < l->shape->n)
            copy->at[i].cells = is;
        else
            copy->rest = is;
    }
    if (!copy && new.v.set == l->v.set && new.bound == l->bound)
        return n;
    to = TAKE(&r->scratch, 1, leaf);
    *to = new;
    note(aTHX_ r, to);
    return &to->node;
}

/* What the caller has then: what it had, but for what the sub may write. That
 * is as the sub left it. */
static const node *
come_back(pTHX_ rhei *r, const run *of, const node *had, const node *out,
          const undo *u)
{
    const node *map;
    const U32 n = of->nwritten;
    UV mask = 0;
    U32 i;
    for (i = 0; i < n; i++) {
        const atom a = younger(aTHX_ r, of->written[i]);
        if (a && IS_HANDED(r, a)) {
            r->handed[a] = r->hand_turn + 1;
            mask |= BIT_OF(a);
        }
    }
    if (mask)
        r->aged++;
    map = outside_after(aTHX_ r, mask, had);
    for (i = 0; i < n; i++) {
        const atom key = of->written[i];
        const leaf *was = find(had, key), *is = find(out, key);
        if (key == KEPT)
            continue;
        if (was && !IS_HANDED(r, key)) {
            /* it had no way in. If what it was a part of had one, it was
             * removed before, and is made again now */
            atom of = key;
            while ((r->atoms[of].how == BY_PART || r->atoms[of].how == BY_OLD)
                   && !IS_HANDED(r, of))
                of = (atom)r->atoms[of].a;
            if (!IS_HANDED(r, of))
                continue;
            if (is && r->atoms[key].many)
                is = meet_leaves(aTHX_ r, was, is);
        }
        if (!is_put_back(r, u, key))
            wrote(aTHX_ r, key);
        if (!is)
            is = late_leaf(r, key);
        if (!is)
            map = without_leaf(aTHX_ r, map, key);
        else if (!was || !same_leaf(was, is))
            map = with_leaf(aTHX_ r, map, is);
    }
    return map;
}

/* What was read, but not yet used, may have been written in the call. */
static void
entry_again(pTHX_ rhei *r, const state *s, UV since, entry *e)
{
    U32 i;
    atom a;
    if (e->fixed)
        EACH (r, e->cells, i, a)
            if (a != ABSENT && r->atoms[a].stored >= since)
                e->v = join(aTHX_ r, e->v, content(aTHX_ r, s, a));
}

static void
read_again(pTHX_ rhei *r, const state *s, UV since)
{
    pin *p;
    int k;
    for (p = r->pins; p; p = p->up)
        for (k = 0; k < p->n; k++) {
            item *it;
            for (it = p->is[k].first; it; it = it->next) {
                U32 j;
                entry_again(aTHX_ r, s, since, &it->e);
                for (j = 0; it->list && j < it->list->n + 2; j++)
                    entry_again(aTHX_ r, s, since,
                                j < it->list->n
                                    ? &it->list->at[j]
                                    : &it->list->rest[j - it->list->n]);
            }
        }
}

static void
lose_own(pTHX_ rhei *r, state *s, const sub_t *sub)
{
    int i;
    state bare = *s;
    /* (its cells have the names there that they had before they got older) */
    bare.map = without_leaf(aTHX_ r, bare.map, KEPT);
    for (i = 0; i < sub->nowns; i++) {
        const var_t *v = &r->vars[sub->owns[i]];
        if (!v->seen && !r->atoms[v->own].shown && leaf_at(r, s, v->own)
            && !has_atom(r, name_now(r, s, v->key), v->own)
            && !in_use(aTHX_ r, r->atoms[v->own].many ? s : &bare, v->own)) {
            lose_leaf(aTHX_ r, s, v->own);
            bare.map = without_leaf(aTHX_ r, s->map, KEPT);
        }
    }
}

/* A call is over. What inner calls of the subs that wait here left is no way
 * for the variables of the outer ones. sub: another that may wait. */
static void
lose_inner(pTHX_ rhei *r, state *s, const sub_t *sub)
{
    const run *of;
    if (sub)
        lose_own(aTHX_ r, s, sub);
    for (of = r->open; of; of = of->outer)
        if (of->sub != sub)
            lose_own(aTHX_ r, s, of->sub);
}


/* A shared sub is called from state s, where the outer calls are held already.
 */
static items
call_apart(pTHX_ rhei *r, state *s, sub_t *sub, run *of,
           const names *own, set_t kept, bool *again)
{
    const node *const had = s->map;
    chunk *const top = r->scratch;
    const size_t used = top->used;
    const state before = *of->in;
    state in, dies;
    undo *mine;
    int i;
    *again = FALSE;
    Zero(&in, 1, state);
    in.undo = (undo *)of->base;
    in.map = hand_over(aTHX_ r, s, of);
    if (own->of == sub)
        for (i = 0; i < sub->nowns; i++)
            in.map = without_leaf(aTHX_ r, in.map, r->vars[sub->owns[i]].key);
    if (meet_again(aTHX_ r, &of->in, &in)) {
        of->again = TRUE;
        of->got_at = ++r->event;
    }
    else if (!before.dead && of->in->map == before.map
             && of->in->undo == before.undo && of->in->facts == before.facts)
        roll_back(r, top, used);
    /* the first time, not to wait a round. Then the way in is known better */
    if (!of->f.out && !of->f.dies && !of->is_read && !of->was_tried) {
        of->was_tried = *again = TRUE;
        read_shared(aTHX_ r, sub, of);
        return NOTHING;
    }
    mine = blurred(aTHX_ r, s->undo, of->base);
    r->aging_turn++;
    dies.dead = TRUE;
    if (of->f.dies) { /* the inner call may die here */
        dies = *of->f.dies;
        dies.undo = mine;
        dies.facts = NULL;
        edit_map(aTHX_ r);
        dies.map = come_back(aTHX_ r, of, had, dies.map, mine);
        name_again(aTHX_ r, &dies, own);
        put_name(aTHX_ r, &dies, KEPT, blur(aTHX_ r, kept));
    }
    if (of->f.out) {
        s->undo = mine;
        s->facts = NULL;
        edit_map(aTHX_ r);
        s->map = come_back(aTHX_ r, of, had, of->f.out->map, mine);
        name_again(aTHX_ r, s, own);
        put_name(aTHX_ r, s, KEPT, blur(aTHX_ r, kept));
    }
    r->edits = NULL;
    r->now++;
    for (i = 0; i < (int)of->nwritten; i++) {
        r->atoms[of->written[i]].touched = r->now;
        if (of->is_written[of->written[i]] == 2)
            stores(aTHX_ r, of->written[i]);
        if (of->written[i] == MATCHED)
            r->matched_at = r->now;
    }
    if (!dies.dead) {
        lose_inner(aTHX_ r, &dies, sub);
        may_die(aTHX_ r, &dies);
    }
    if (!of->f.out) { /* it has not come back so far */
        s->dead = TRUE;
        return NOTHING;
    }
    read_again(aTHX_ r, s, r->now);
    return given_by(aTHX_ r, &of->f, of->want);
}

/* The shared run that is read now calls this one. */
static void
uses(pTHX_ rhei *r, run *of)
{
    run *const by = r->writer;
    U32 i;
    if (!by)
        return;
    for (i = 0; i < by->nuses; i++)
        if (by->uses[i] == of)
            return;
    if (by->nuses == by->cap_uses) {
        run **all;
        by->cap_uses = by->cap_uses * 2 + 8;
        all = TAKE(&r->memory, by->cap_uses, run *);
        if (by->nuses)
            Copy(by->uses, all, by->nuses, run *);
        by->uses = all;
    }
    by->uses[by->nuses++] = of;
}

/* Would it give more now? */
static bool
is_stale(const rhei *r, const run *of)
{
    U32 i;
    if (!of->read_at || of->got_at > of->read_at || r->news_at > of->read_at)
        return TRUE;
    for (i = 0; i < of->nuses; i++)
        if (of->uses[i]->gave_at > of->read_at)
            return TRUE;
    return FALSE;
}

static items
call_again(pTHX_ rhei *r, state *s, sub_t *sub, run *of)
{
    const run *one = sub->shared;
    /* (it calls itself, if it runs now) */
    const sub_t *of_names = sub->run ? sub : r->here;
    state in, *held;
    names first, *const own = &first, *n;
    const run *open;
    undo *mine;
    bool is_shared, again;
    int i;
    set_t kept;
    const state was = *s;
    while (one && one != of)
        one = one->up;
    is_shared = one != NULL;
    for (one = sub->shared; one; one = one->up)
        if (one->is_read)
            of_names = sub;
    first.of = of_names;
    first.next = NULL;
    /* those that wait for it have names too */
    for (open = r->open; open && open != of; open = open->outer) {
        for (n = own; n && n->of != open->sub; n = n->next)
            NOOP;
        if (!n && (!of->enters || of->enters[open->sub->index])) {
            n = TAKE(&r->scratch, 1, names);
            n->of = open->sub;
            n->next = own->next;
            own->next = n;
        }
    }
    of->f.called_again = TRUE;
    if (!of->f.dies && r->catching > 1 && !is_shared)
        of->again = TRUE;
    for (n = own; n; n = n->next) {
        /* (it may have names of its own for the variables of these) */
        n->is_entered =
            n->of == sub || !of->enters || of->enters[n->of->index];
        for (i = 0; n->is_entered && i < n->of->nowns; i++)
            age_own(aTHX_ r, s, n->of->owns[i]);
    }
    kept = name_now(r, s, KEPT);
    for (n = own; n; n = n->next) {
        hold_outside(aTHX_ r, s, of, n->of);
        n->own = TAKE(&r->scratch, n->of->nowns + 1, set_t);
        for (i = 0; i < n->of->nowns; i++)
            n->own[i] = name_now(r, s, r->vars[n->of->owns[i]].key);
    }
    if (is_shared) {
        uses(aTHX_ r, of);
        const items gives = call_apart(aTHX_ r, s, sub, of, own, kept, &again);
        if (!again || r->gave_up)
            return gives;
        *s = was;
        return call_again(aTHX_ r, s, sub, of);
    }
    r->joined++;
    in = *s;
    in.undo = (undo *)of->base;
    in.facts = NULL;
    if (of_names == sub)
        for (i = 0; i < sub->nowns; i++)
            put_name(aTHX_ r, &in, r->vars[sub->owns[i]].key, 0);
    if (meet_again(aTHX_ r, &of->in, &in))
        of->again = TRUE;
    mine = blurred(aTHX_ r, s->undo, of->base);
    held = of->f.dies;
    if (held) { /* the inner call may die here */
        state dies = *held;
        dies.undo = mine;
        edit_map(aTHX_ r);
        name_again(aTHX_ r, &dies, own);
        put_name(aTHX_ r, &dies, KEPT, blur(aTHX_ r, kept));
        r->edits = NULL;
        lose_inner(aTHX_ r, &dies, sub);
        may_die(aTHX_ r, &dies);
    }
    /* it has not come back so far */
    if (!of->f.out) {
        s->dead = TRUE;
        return NOTHING;
    }
    *s = *of->f.out;
    s->undo = mine;
    s->facts = NULL;
    edit_map(aTHX_ r);
    name_again(aTHX_ r, s, own);
    put_name(aTHX_ r, s, KEPT, blur(aTHX_ r, kept));
    r->edits = NULL;
    r->joined_at = ++r->now;
    read_again(aTHX_ r, s, of->began + 1);
    return given_by(aTHX_ r, &of->f, of->want);
}

static items run_unseen(pTHX_ rhei *r, state *s, const op_t *o);

/* Reads a sub once from the state that its run has now, and says if that gave
 * more than before. */
static bool
read_once(pTHX_ rhei *r, sub_t *sub, run *now, frame *up)
{
    state *turn = copy_state(aTHX_ r, now->in);
    state *out = now->f.out ? copy_state(aTHX_ r, now->f.out) : NULL,
          *dies = now->f.dies ? copy_state(aTHX_ r, now->f.dies) : NULL;
    const list_t *list = now->f.list;
    const value_t scalar = now->f.scalar;
    sub_t *here = r->here;
    const int was_want = r->want;
    const char *label = r->label, *file = r->file;
    const line_t line = r->line;
    frame *was_up = r->frame;
    now->again = FALSE;
    now->f.kind = SUB;
    now->f.up = up;
    now->f.depth = DEPTH(turn);
    now->f.matched = name_now(r, turn, MATCHED);
    now->f.died_with = NULL;
    sub->was_read = TRUE;
    r->depth++;
    r->here = sub;
    r->want = now->want;
    r->frame = &now->f;
    r->line = sub->line;
    r->file = sub->file;
    r->label = NULL;
    leave_with(aTHX_ r, &now->f, turn,
               sub == r->unseen
                   ? run_unseen(aTHX_ r, turn, sub->tree)
                   : statements(aTHX_ r, turn, first_of(sub)));
    r->frame = was_up;
    r->want = was_want;
    r->here = here;
    r->depth--;
    r->label = label;
    if (r->gave_up)
        return FALSE;
    r->file = file;
    r->line = line;
    return (now->f.out && (!out || meet(aTHX_ r, &out, now->f.out)))
           || (now->f.dies && (!dies || meet(aTHX_ r, &dies, now->f.dies)))
           || (now->f.list && (!list || !same_list(list, now->f.list)))
           || now->f.scalar.type != scalar.type
           || now->f.scalar.set != scalar.set;
}

/* -- summaries */

static int
by_number(const void *a, const void *b)
{
    const atom x = ((const told_t *)a)->a, y = ((const told_t *)b)->a;
    return x < y ? -1 : x > y;
}

static const told_t *
told_of(const summary *m, atom a)
{
    told_t key;
    key.a = a;
    return m->n ? (const told_t *)bsearch(&key, m->told, m->n, sizeof(told_t),
                                          by_number)
                : NULL;
}

/* Which thing of this call stands for which one of the summary. */
typedef struct {
    const summary *of;
    const sub_t *sub;
    const state *s;
    atom *to, *from; /* by atom, or 0 */
    U32 size;
    pile done; /* those with a `to` */
} fitting;

/* The sub makes it, so it has the same number in each call. */
static bool
is_its_own(const rhei *r, const sub_t *sub, atom a)
{
    const atom_t *t = &r->atoms[a];
    return t->how == BY_OP
               ? (INT2PTR(const op_t *, t->a))->in == (sub_t *)sub
           : t->how == BY_VAR ? r->vars[t->a].owner == sub->index + 1
                              : FALSE;
}

static bool
stands_for(pTHX_ rhei *r, fitting *f, atom a, atom b)
{
    const atom_t *t = &r->atoms[a], *u = &r->atoms[b];
    const told_t *was;
    if (a <= MATCHED || b <= MATCHED || t->kind == TEXT || u->kind == TEXT)
        return a == b;
    if (a >= f->size || b >= f->size)
        return FALSE;
    if (f->to[a] || f->from[b])
        return f->to[a] == b;
    was = told_of(f->of, a);
    if (was ? was->many != u->many || was->passed != u->passed
                  || was->weak != u->weak || was->fixed != u->fixed
                  || was->deferred != u->deferred
                  || (u->taken && !was->taken) || (u->shown && !was->shown)
            : t->many != u->many || t->passed != u->passed
                  || t->weak != u->weak || t->fixed != u->fixed
                  || t->deferred != u->deferred
                  || (t->many && f->of->many_turn != r->many_turn))
        return FALSE;
    if (a != b) {
        if (t->how != u->how || t->kind != u->kind
            || t->is_stash != u->is_stash || t->of_sig != u->of_sig
            || t->leaked != u->leaked || t->made_late != u->made_late)
            return FALSE;
        switch (t->how) {
        case BY_PART:
        case BY_WRITE:
        case BY_PIECE:
        case BY_LAST:
            if (t->b != u->b)
                return FALSE;
            /* FALLTHROUGH */
        case BY_OLD:
            if (!stands_for(aTHX_ r, f, (atom)t->a, (atom)u->a))
                return FALSE;
            break;
        case BY_VAR:
            if (r->vars[t->a].perls || r->vars[u->a].perls
                || r->vars[t->a].seen != r->vars[u->a].seen
                || r->vars[t->a].stays != r->vars[u->a].stays
                || r->vars[t->a].of_sub != r->vars[u->a].of_sub)
                return FALSE;
            /* FALLTHROUGH */
        case BY_OP:
            if (t->kind == NAME || t->kind == GLOB_
                || (t->kind == CODE && t->b != u->b)
                || is_its_own(r, f->sub, a) || is_its_own(r, f->sub, b))
                return FALSE;
            break;
        default:
            return FALSE;
        }
    }
    f->to[a] = b;
    f->from[b] = a;
    pile_on(aTHX_ &f->done, &a, 1);
    return TRUE;
}

static bool
sets_fit(pTHX_ rhei *r, fitting *f, set_t a, set_t b)
{
    U32 i, k = 0;
    if (r->sets[a].n != r->sets[b].n)
        return FALSE;
    /* first those that can go one way only, then the others in their order */
    for (i = 0; i < r->sets[a].n; i++) {
        const atom x = r->sets[a].at[i];
        const bool is_fixed = x <= MATCHED || r->atoms[x].kind == TEXT;
        const bool has_one = is_fixed || f->to[x];
        const atom y = has_one && !is_fixed ? f->to[x] : x;
        if (has_atom(r, b, y) ? !stands_for(aTHX_ r, f, x, y) : has_one)
            return FALSE;
    }
    for (i = 0; i < r->sets[a].n; i++) {
        const atom x = r->sets[a].at[i];
        if (x <= MATCHED || r->atoms[x].kind == TEXT
            || f->to[x])
            continue;
        while (k < r->sets[b].n
               && (r->sets[b].at[k] <= MATCHED
                   || r->atoms[r->sets[b].at[k]].kind == TEXT
                   || r->sets[b].at[k] >= f->size
                   || f->from[r->sets[b].at[k]]))
            k++;
        if (k == r->sets[b].n
            || !stands_for(aTHX_ r, f, x, r->sets[b].at[k]))
            return FALSE;
    }
    return TRUE;
}

static bool
leaves_fit(pTHX_ rhei *r, fitting *f, const told_t *t, atom b)
{
    const leaf *x = find(f->of->in, t->a), *y = find(f->s->map, b);
    U32 i;
    if (!(t->how & (WAS_READ | REST_READ | WAS_IN_USE | WAS_IDLE)))
        return TRUE;
    if (!x != !y)
        return FALSE;
    if (t->how & (WAS_IN_USE | WAS_IDLE) && x
        && in_use(aTHX_ r, f->s, b) != cBOOL(t->how & WAS_IN_USE))
        return FALSE;
    if (!x || !(t->how & (WAS_READ | REST_READ)))
        return TRUE;
    if (t->a == MATCHED)
        return x->v.set == y->v.set;
    if (t->how & WAS_READ
        && (x->v.type != y->v.type
            || !sets_fit(aTHX_ r, f, x->v.set, y->v.set)))
        return FALSE;
    if (x->classes != y->classes || !sets_fit(aTHX_ r, f, x->bound, y->bound)
        || !x->shape != !y->shape)
        return FALSE;
    if (!x->shape)
        return TRUE;
    if (x->shape->n != y->shape->n)
        return FALSE;
    for (i = 0; i < x->shape->n; i++)
        if (x->shape->at[i].part != y->shape->at[i].part
            || !sets_fit(aTHX_ r, f, x->shape->at[i].cells,
                         y->shape->at[i].cells))
            return FALSE;
    return sets_fit(aTHX_ r, f, x->shape->rest, y->shape->rest);
}

/* What the summary says of a, for this call. */
static atom
its(pTHX_ rhei *r, const fitting *f, atom a)
{
    const atom_t t = r->atoms[a];
    atom of;
    if (a <= MATCHED || t.kind == TEXT)
        return a;
    if (a < f->size && f->to[a])
        return f->to[a];
    if (t.how != BY_PART && t.how != BY_OLD && !IS_FOR(&t))
        return a;
    of = its(aTHX_ r, f, (atom)t.a);
    return of == (atom)t.a ? a : atom_by(aTHX_ r, t.how, t.kind, of, t.b);
}

static set_t
its_set(pTHX_ rhei *r, const fitting *f, set_t set)
{
    pile all;
    U32 i;
    pile_start(&all);
    for (i = 0; i < r->sets[set].n; i++) {
        const atom a = its(aTHX_ r, f, r->sets[set].at[i]);
        pile_on(aTHX_ &all, &a, 1);
    }
    return pile_done(aTHX_ r, &all);
}

/* The call that starts at f->s finds all that this one read, as it was. */
static bool
call_fits(pTHX_ rhei *r, fitting *f)
{
    const summary *m = f->of;
    U32 i, k = 0;
    if (m->objects && m->objects != r->nobjects)
        return FALSE;
    for (i = 0; i < m->n; i++) {
        const atom a = m->told[i].a;
        if ((a <= MATCHED || r->atoms[a].kind == TEXT
             || (r->atoms[a].kind == NAME && r->atoms[a].how == BY_VAR))
            && m->told[i].how & ~WAS_WRITTEN
            && ((a > MATCHED && !stands_for(aTHX_ r, f, a, a))
                || !leaves_fit(aTHX_ r, f, &m->told[i], a)))
            return FALSE;
    }
    for (i = 0;;) {
        for (; k < f->done.n; k++) {
            const atom a = f->done.at[k];
            const told_t *t = told_of(m, a);
            if (t && !leaves_fit(aTHX_ r, f, t, f->to[a]))
                return FALSE;
        }
        /* and what was read, but nothing that was read leads there */
        while (i < m->n
               && (m->told[i].a <= MATCHED
                   || r->atoms[m->told[i].a].kind == TEXT
                   || !(m->told[i].how & ~WAS_WRITTEN)
                   || f->to[m->told[i].a]))
            i++;
        if (i == m->n)
            return TRUE;
        if (!stands_for(aTHX_ r, f, m->told[i].a,
                        its(aTHX_ r, f, m->told[i].a)))
            return FALSE;
    }
}

/* A leaf of the summary, with the things of this call. */
static const leaf *
its_leaf(pTHX_ rhei *r, const fitting *f, const leaf *l, atom key)
{
    leaf *to = TAKE(&r->scratch, 1, leaf);
    U32 k;
    *to = *l;
    to->node.key = key;
    to->v.set = its_set(aTHX_ r, f, l->v.set);
    to->bound = its_set(aTHX_ r, f, l->bound);
    if (l->shape) {
        shape *new = new_shape(aTHX_ r, l->shape->n);
        for (k = 0; k < new->n; k++) {
            new->at[k].part = l->shape->at[k].part;
            new->at[k].cells = its_set(aTHX_ r, f, l->shape->at[k].cells);
        }
        new->rest = its_set(aTHX_ r, f, l->shape->rest);
        to->shape = new;
    }
    return to;
}

/* What that call leaves, on one way out. NULL: it does not fit after all. */
static state *
left_by(pTHX_ rhei *r, const fitting *f, const node *out)
{
    const summary *m = f->of;
    const node *map;
    state in = *f->s;
    U32 i;
    in.facts = NULL;
    for (i = 0; i < m->n; i++) {
        const leaf *mark =
            m->told[i].how & WAS_IN_USE
                ? find(out, mark_of(aTHX_ r, m->told[i].a))
                : NULL;
        if (mark) {
            state was = in;
            age(aTHX_ r, &in, m->told[i].a);
            if (has_atom(r, mark->v.set, ABSENT))
                (void)meet(aTHX_ r, &(state *){&in}, &was);
        }
    }
    map = in.map;
    for (i = 0; i < m->n; i++)
        if (m->told[i].how & WAS_GONE && find(map, m->told[i].a))
            return NULL;
    for (i = 0; i < m->n; i++) {
        const leaf *l;
        atom key;
        if (!(m->told[i].how & WAS_WRITTEN))
            continue;
        key = its(aTHX_ r, f, m->told[i].a);
        l = find(out, m->told[i].a);
        /* not written on this way: it is as this call has it */
        if (l && l == find(m->in, m->told[i].a))
            continue;
        if (!l) {
            map = without_leaf(aTHX_ r, map, key);
            continue;
        }
        l = its_leaf(aTHX_ r, f, l, key);
        map = with_leaf(aTHX_ r, map, r->nlate ? with_late(aTHX_ r, l) : l);
    }
    in.map = map;
    return copy_state(aTHX_ r, &in);
}

static void
look_at_class(pTHX_ rhei *r, state *s, SV *name, set_t things, bool any);
static void complain_of_call(pTHX_ rhei *r, SV *why, bool has_line);
static void call_is_fine(pTHX_ rhei *r);
static void call_has_line(pTHX_ rhei *r, line_t line);
static void throw(pTHX_ rhei * r, value_t v);

/* What the call does to all that is not in its state. */
static void
do_again(pTHX_ rhei *r, const fitting *f)
{
    const summary *m = f->of;
    state s = *f->s;
    U32 i;
    if (r->pins || r->writer) /* what is held gets older too */
        for (i = 0; i < m->n; i++)
            if (m->told[i].how & WAS_IN_USE) {
                const atom mark = mark_of(aTHX_ r, m->told[i].a);
                if ((m->out && find(m->out, mark))
                    || (m->dies && find(m->dies, mark)))
                    age(aTHX_ r, &s, m->told[i].a);
            }
    s.map = NULL;
    for (i = 0; i < m->n; i++) {
        const told_t *t = &m->told[i];
        atom a;
        if (!(t->how & WAS_WRITTEN) && !t->gets_taken && !t->gets_weak
            && !t->gets_fixed && !t->gets_deferred)
            continue;
        a = its(aTHX_ r, f, t->a);
        r->atoms[a].taken = r->atoms[a].taken || t->gets_taken;
        r->atoms[a].fixed = r->atoms[a].fixed || t->gets_fixed;
        r->atoms[a].deferred = r->atoms[a].deferred || t->gets_deferred;
        if (t->gets_weak && !r->atoms[a].weak)
            r->atoms[a].weak = r->shared_grew = news(r);
        if (!(t->how & WAS_WRITTEN))
            continue;
        if (t->had)
            put(aTHX_ r, &s, its_leaf(aTHX_ r, f, t->had, a));
        written_now(aTHX_ r, a);
        if (t->gets_value)
            stores(aTHX_ r, a);
        if (a == MATCHED)
            r->matched_at = r->now;
    }
    for (i = 0; i < m->ndeeds; i++) {
        const deed *d = &m->deeds[i];
        value_t v = d->v;
        v.set = its_set(aTHX_ r, f, v.set);
        switch (d->what) {
        case IS_READ_BY:
            note_read(aTHX_ r, d->k, v.type);
            break;
        case IS_SAID_OF:
            complain_of_call(aTHX_ r, d->text, d->any);
            break;
        case IS_FINE:
            call_is_fine(aTHX_ r);
            break;
        case HAS_LINE:
            call_has_line(aTHX_ r, d->line);
            break;
        case IS_THROWN:
            throw(aTHX_ r, v);
            break;
        case HAS_MATCHED:
            d->k->matched = both(aTHX_ r, d->k->matched, v.set);
            break;
        case GETS_CLASS:
            look_at_class(aTHX_ r, &s, d->text, v.set, d->any);
        }
    }
}

/* What a call gives and leaves, as a summary has it. */
typedef struct {
    const summary *of; /* or NULL */
    state *out, *dies;
    value_t scalar;
    list_t *list;
} told_call;

static told_call
ask_summaries(pTHX_ rhei *r, const state *s, sub_t *sub, int want)
{
    told_call is;
    const summary *m;
    U32 k;
    Zero(&is, 1, told_call);
    /* what holds for the whole program may be another now */
    if (sub->told_at != r->news_at) {
        sub->told = NULL;
        sub->ntold = 0;
        sub->told_at = r->news_at;
    }
    for (m = sub->told; m && !is.of; m = m->next) {
        fitting f;
        if (m->want != want || m->places != r->places
            || m->is_caught != cBOOL(r->catching)
            || m->is_pinned != cBOOL(r->pins))
            continue;
        Zero(&f, 1, fitting);
        pile_start(&f.done);
        f.of = m;
        f.sub = sub;
        f.s = s;
        f.size = r->natoms;
        if (f.size > r->cap_fit) {
            const U32 was = r->cap_fit;
            r->cap_fit = f.size * 2;
            Renew(r->fit_to, r->cap_fit, atom);
            Renew(r->fit_from, r->cap_fit, atom);
            Zero(r->fit_to + was, r->cap_fit - was, atom);
            Zero(r->fit_from + was, r->cap_fit - was, atom);
        }
        f.to = r->fit_to;
        f.from = r->fit_from;
        if (call_fits(aTHX_ r, &f)) {
            /* (what is not in the state comes after it is sure) */
            pin *const pins = r->pins;
            run *const writer = r->writer;
            r->pins = NULL;
            r->writer = NULL;
            if (m->out)
                is.out = left_by(aTHX_ r, &f, m->out);
            if (m->dies)
                is.dies = left_by(aTHX_ r, &f, m->dies);
            r->pins = pins;
            r->writer = writer;
            if ((!m->out || is.out) && (!m->dies || is.dies)) {
                is.of = m;
                do_again(aTHX_ r, &f);
            }
            r->nheld += is.of != NULL;
            is.scalar = m->scalar;
            is.scalar.set = its_set(aTHX_ r, &f, m->scalar.set);
            if (m->list) {
                is.list = list_join(aTHX_ r, m->list, m->list);
                for (k = 0; k < is.list->n + 2; k++) {
                    entry *e = k < is.list->n
                                   ? &is.list->at[k]
                                   : &is.list->rest[k - is.list->n];
                    e->cells = its_set(aTHX_ r, &f, e->cells);
                    e->v.set = its_set(aTHX_ r, &f, e->v.set);
                }
            }
        }
        for (k = 0; k < f.done.n; k++) {
            f.from[f.to[f.done.at[k]]] = 0;
            f.to[f.done.at[k]] = 0;
        }
        if (f.done.at != f.done.few)
            Safefree(f.done.at);
    }
    return is;
}

static void
lose_marks(pTHX_ rhei *r, const teller *t, state *s)
{
    U32 i;
    for (i = 0; s && !s->dead && i < t->n; i++)
        if (t->told[i].how & WAS_IN_USE)
            s->map = without_leaf(aTHX_ r, s->map,
                                  mark_of(aTHX_ r, t->told[i].a));
}

/* From here on, what the sub does is told. */
static void
start_telling(pTHX_ rhei *r, const state *s, const frame *f)
{
    teller *t = r->tellers;
    if (t)
        r->tellers = t->next;
    else
        t = TAKE(&r->memory, 1, teller);
    t->in = s->map;
    t->frame = f;
    t->fails = t->aged = FALSE;
    t->objects = t->ndeeds = 0;
    r->telling = t;
}

/* That sub is over. */
static void
stop_telling(pTHX_ rhei *r, frame *f)
{
    teller *t = r->telling;
    U32 i;
    r->telling = NULL;
    lose_marks(aTHX_ r, t, f->out);
    lose_marks(aTHX_ r, t, f->dies);
    for (i = 0; i < t->n; i++)
        t->at[t->told[i].a] = 0;
    t->n = 0;
    t->next = r->tellers;
    r->tellers = t;
}

static void
keep_summary(pTHX_ rhei *r, sub_t *sub, const frame *f, int want)
{
    const teller *t = r->telling;
    summary *m;
    U32 i;
    m = TAKE(&r->scratch, 1, summary);
    m->want = want;
    m->places = f->places;
    m->is_caught = cBOOL(r->catching);
    m->is_pinned = cBOOL(r->pins);
    m->many_turn = r->many_turn;
    m->objects = t->objects;
    m->n = t->n;
    m->told = TAKE(&r->scratch, t->n + 1, told_t);
    Copy(t->told, m->told, t->n, told_t);
    for (i = 0; i < t->n; i++) {
        told_t *it = &m->told[i];
        const atom_t *a = &r->atoms[it->a];
        it->gets_taken = !it->taken && a->taken;
        it->gets_weak = !it->weak && a->weak;
        it->gets_fixed = !it->fixed && a->fixed;
        it->gets_deferred = !it->deferred && a->deferred;
    }
    m->ndeeds = t->ndeeds;
    m->deeds = TAKE(&r->scratch, t->ndeeds + 1, deed);
    Copy(t->deeds, m->deeds, t->ndeeds, deed);
    qsort(m->told, m->n, sizeof(told_t), by_number);
    m->in = t->in;
    m->out = f->out ? f->out->map : NULL;
    m->dies = f->dies ? f->dies->map : NULL;
    m->gives = f->gives;
    m->scalar = f->scalar;
    m->list = f->list;
    m->next = sub->told;
    sub->told = m;
    sub->ntold++;
    r->nmade++;
}

/* Is what the call did inside of what the summary says? */
static bool
is_inside(pTHX_ rhei *r, const state *said, const state *did)
{
    const bool grew = r->grew;
    bool is;
    if (!did || did->dead)
        return TRUE;
    if (!said)
        return FALSE;
    r->grew = FALSE;
    (void)meet_maps(aTHX_ r, said->map, did->map);
    is = !r->grew;
    r->grew = grew;
    return is;
}

/* What a sub may change besides its state, to see if the summary said it. */
typedef struct {
    atom_t *atoms;
    U32 natoms;
    atom *ops;
    UV now, news_at, matched_at;
    U32 nops;
    bool ever_grew;
} surroundings;

static UV
sum_up(const void *of, size_t n, UV h)
{
    const U8 *at = (const U8 *)of;
    while (n--)
        h = (h ^ *at++) * 1099511628211U;
    return h;
}

/* Each op of the sub, with what it reads for each call. */
static void
sum_ops(pTHX_ const op_t *o, pile *to)
{
    for (; o; o = o->sibling) {
        op_t copy = *o;
        const struct read *of;
        UV h;
        atom two[2];
        copy.reads = NULL;
        h = sum_up(&copy, sizeof(op_t), 14695981039346656037U);
        for (of = o->reads; of; of = of->next) {
            h = sum_up(&of->call, sizeof(of->call), h);
            h = sum_up(&of->has, sizeof(of->has), h);
        }
        two[0] = (atom)h;
        two[1] = o->line;
        pile_on(aTHX_ to, two, 2);
        sum_ops(aTHX_ o->first, to);
    }
}

static void
look_around(pTHX_ rhei *r, const sub_t *sub, surroundings *w)
{
    pile ops;
    pile_start(&ops);
    sum_ops(aTHX_ sub->tree, &ops);
    if (r->caller) {
        op_t copy = *r->caller;
        copy.sibling = copy.first = NULL;
        copy.reads = NULL;
        sum_ops(aTHX_ &copy, &ops);
    }
    w->nops = ops.n;
    Newx(w->ops, ops.n, atom);
    Copy(ops.at, w->ops, ops.n, atom);
    if (ops.at != ops.few)
        Safefree(ops.at);
    w->natoms = r->natoms;
    Newx(w->atoms, w->natoms, atom_t);
    Copy(r->atoms, w->atoms, w->natoms, atom_t);
    w->now = r->now;
    w->news_at = r->news_at;
    w->matched_at = r->matched_at;
    w->ever_grew = r->ever_grew;
    r->ever_grew = FALSE;
}

/* What the call changed that the summary did not, or NULL. began: when the
 * call did. */
static const char *
what_changed(pTHX_ rhei *r, const sub_t *sub, surroundings *w, UV began)
{
    surroundings is;
    const char *what = NULL;
    U32 i;
    if (r->ever_grew)
        what = "all that anything had";
    r->ever_grew = r->ever_grew || w->ever_grew;
    if (r->news_at != w->news_at)
        what = "the news";
    if (r->matched_at > began && w->matched_at <= began)
        what = "the last match";
    for (i = 0; i < w->natoms; i++) {
        const atom_t *a = &w->atoms[i], *b = &r->atoms[i];
        if (a->taken != b->taken || a->shown != b->shown
            || a->passed != b->passed || a->weak != b->weak
            || a->deferred != b->deferred || a->of_sig != b->of_sig
            || a->fixed != b->fixed || a->leaked != b->leaked)
            what = "what is said of a thing";
        if ((b->touched > began && a->touched <= began)
            || (b->stored > began && a->stored <= began))
            what = "when a thing was written";
    }
    {
        const bool grew = r->ever_grew;
        look_around(aTHX_ r, sub, &is);
        r->ever_grew = grew;
    }
    for (i = 0; i < w->nops && i < is.nops; i++)
        if (w->ops[i] != is.ops[i])
            what = "what is said of an op";
    Safefree(w->ops);
    Safefree(w->atoms);
    Safefree(is.ops);
    Safefree(is.atoms);
    return what;
}

static void
hold_to(pTHX_ rhei *r, const sub_t *sub, const told_call *is, const frame *f,
        surroundings *before, UV began)
{
    const value_t all = join(aTHX_ r, is->scalar, f->scalar);
    const char *what = what_changed(aTHX_ r, sub, before, began);
    if (!is_inside(aTHX_ r, is->out, f->out)
        || !is_inside(aTHX_ r, is->dies, f->dies)
        || all.type != is->scalar.type || all.set != is->scalar.set
        || (f->gives && !is->of->gives)
        || (f->list
            && (!is->list
                || !same_list(is->list,
                              list_join(aTHX_ r, is->list, f->list)))))
        what = "what it leaves";
    if (what)
        give_up(aTHX_ r, "a summary of %s that does not hold: %s",
                SvPV_nolen(sub->full), what);
}

/* May this call have a summary? */
static bool
is_told(const rhei *r, const sub_t *sub)
{
    return !sub->is_main && !r->is_late && !r->is_loose && !r->apart
           && sub->nfailed < MOST_FAILS;
}

static items
use_summary(pTHX_ rhei *r, state *s, sub_t *sub, const told_call *is, int want)
{
    frame f;
    if (is->dies) {
        lose_inner(aTHX_ r, is->dies, sub);
        may_die(aTHX_ r, is->dies);
    }
    if (!is->out) {
        s->dead = TRUE;
        return NOTHING;
    }
    Zero(&f, 1, frame);
    f.places = r->places;
    f.gives = is->of->gives;
    f.scalar = is->scalar;
    f.list = is->list;
    *s = *is->out;
    return given_by(aTHX_ r, &f, want);
}

/* Reads a sub from the state s on. The names of its arguments are there
 * already. */
static items
read_sub(pTHX_ rhei *r, state *s, sub_t *sub, int want)
{
    run now;
    bool grew;
    told_call is;
    surroundings before;
    teller *const outer = r->telling;
    if (r->depth >= DEEPEST_CALL) {
        give_up(aTHX_ r, "calls are nested too deeply");
        return NOTHING;
    }
    Zero(&is, 1, told_call);
    r->telling = NULL;
    Zero(&now, 1, run);
    now.in = copy_state(aTHX_ r, s);
    now.in->facts = NULL;
    now.want = want;
    now.f.places = r->places;
    now.base = s->undo;
    now.pins = r->pins;
    now.began = r->now;
    now.up = sub->run;
    sub->run = &now;
    now.sub = sub;
    now.outer = r->open;
    r->open = &now;
    if (is_told(r, sub)) {
        is = ask_summaries(aTHX_ r, s, sub, want);
        if (is.of && sub->times) /* only what was read counts */
            sub->times--;
        if (is.of && !HOLDS) {
            r->telling = outer;
            sub->run = now.up;
            r->open = now.outer;
            return use_summary(aTHX_ r, s, sub, &is, want);
        }
        if (is.of)
            look_around(aTHX_ r, sub, &before);
        else if (sub->ntold < MOST_SUMMARIES)
            start_telling(aTHX_ r, s, &now.f);
    }
    /* it is more than 1 in a sub that is called in an eval */
    if (r->catching)
        r->catching++;
    do
        grew = read_once(aTHX_ r, sub, &now, r->frame);
    while (!r->gave_up && (now.again || (now.f.called_again && grew)));
    if (r->catching)
        r->catching--;
    if (r->telling) {
        if (r->telling->fails)
            sub->nfailed++;
        else if (!r->gave_up)
            keep_summary(aTHX_ r, sub, &now.f, want);
        stop_telling(aTHX_ r, &now.f);
    }
    r->telling = outer;
    if (outer)
        outer->fails = TRUE;
    if (is.of && !r->gave_up)
        hold_to(aTHX_ r, sub, &is, &now.f, &before, now.began);
    sub->run = now.up;
    r->open = now.outer;
    if (now.f.dies) {
        lose_inner(aTHX_ r, now.f.dies, sub);
        may_die(aTHX_ r, now.f.dies);
    }
    if (!now.f.out || r->gave_up) {
        s->dead = TRUE;
        return NOTHING;
    }
    *s = *now.f.out;
    return given_by(aTHX_ r, &now.f, want);
}

/* Is this a variable of the sub, or its name, that nothing leads to after a
 * call? gone: the state without those names. */
static bool
goes_with(pTHX_ rhei *r, const sub_t *sub, const state *gone, atom key)
{
    int i;
    for (i = 0; i < sub->nowns; i++) {
        const var_t *v = &r->vars[sub->owns[i]];
        if (key == v->key)
            return !v->seen;
        if (key == v->own)
            return !v->seen && !r->atoms[key].shown
                   && !in_use(aTHX_ r, gone, key);
    }
    return FALSE;
}

/* Does a call find something else in what the sub wrote? What it only passes
 * on is as the caller has it. */
static bool
left_more(pTHX_ rhei *r, const run *of, const sub_t *sub, const node *was,
          const state *now)
{
    state gone;
    items gives;
    pin p;
    bool more = FALSE;
    U32 i;
    int k;
    if (!now || now->dead)
        return FALSE;
    if (!was)
        return TRUE;
    gone = *now;
    gone.map = without_leaf(aTHX_ r, gone.map, KEPT);
    for (k = 0; k < sub->nowns; k++)
        if (!r->vars[sub->owns[k]].seen)
            gone.map =
                without_leaf(aTHX_ r, gone.map, r->vars[sub->owns[k]].key);
    gives = given_by(aTHX_ r, &of->f, of->want);
    HOLD(r, p, &gives, 1);
    for (i = 0; i < of->nwritten && !more; i++) {
        const atom key = of->written[i];
        const leaf *a = find(was, key), *b = find(now->map, key);
        more = a != b && key != KEPT && (!a || !b || !same_leaf(a, b))
               && !goes_with(aTHX_ r, sub, &gone, key);
    }
    LET_GO(r, p);
    return more;
}

/* A sub that was read often is read for all its calls at once: what they bring
 * is joined, and each gets what the sub has given so far. follow() reads the
 * program again until no such sub gets or gives more. */
static void
read_shared(pTHX_ rhei *r, sub_t *sub, run *of)
{
    const int catching = r->catching;
    const bool is_late = r->is_late;
    pin *pins = r->pins;
    U8 *enters = r->enters, *had;
    run *writer = r->writer;
    run *const open = r->open;
    const U32 nwritten = of->nwritten, nstored = of->nstored;
    const frame was = of->f;
    const node *const out = was.out && !was.out->dead ? was.out->map : NULL,
               *const dies =
                   was.dies && !was.dies->dead ? was.dies->map : NULL;
    if (of->is_read || r->gave_up)
        return;
    of->is_read = TRUE;
    of->read_at = ++r->event;
    r->is_late = of->by_late;
    had = TAKE(&r->scratch, r->nsubs, U8);
    Copy(of->enters, had, r->nsubs, U8);
    r->enters = of->enters;
    r->writer = of;
    r->open = of;
    of->sub = sub;
    r->pins = NULL;
    r->catching = 2;
    if ((read_once(aTHX_ r, sub, of, NULL)
         && (left_more(aTHX_ r, of, sub, out, of->f.out)
             || left_more(aTHX_ r, of, sub, dies, of->f.dies)
             || (of->f.list
                 && (!was.list || !same_list(was.list, of->f.list)))
             || was.scalar.type != of->f.scalar.type
             || was.scalar.set != of->f.scalar.set))
        || memNE(had, of->enters, r->nsubs) || nwritten != of->nwritten
        || nstored != of->nstored) {
        r->shared_grew = TRUE;
        of->gave_at = ++r->event;
    }
    r->enters = enters;
    r->writer = writer;
    r->open = open;
    r->catching = catching;
    r->pins = pins;
    of->is_read = FALSE;
    r->is_late = is_late;
}

static items
call_shared(pTHX_ rhei *r, state *s, sub_t *sub, int want)
{
    run *of;
    int i;
    items gives;
    for (of = sub->shared;
         of && (of->want != want || of->f.places != r->places); of = of->up)
        NOOP;
    if (!of) {
        of = TAKE(&r->memory, 1, run);
        of->f.places = r->places;
        of->want = want;
        of->up = sub->shared;
        of->in = TAKE(&r->memory, 1, state);
        of->in->dead = TRUE;
        of->enters = TAKE(&r->memory, r->nsubs, U8);
        of->enters[sub->index] = TRUE;
        sub->shared = of;
    }
    if (r->is_late && !of->by_late)
        of->by_late = r->late_grew = news(r);
    of->again = FALSE;
    gives = call_again(aTHX_ r, s, sub, of);
    if (of->again)
        r->shared_grew = TRUE;
    if (r->enters)
        for (i = 0; i < r->nsubs; i++)
            r->enters[i] |= of->enters[i];
    return gives;
}

static items call_c(pTHX_ rhei *r, state *s, const op_t *o, const CV *cv,
                    const items *args);

/* A call in what is read apart. */
static items
not_followed(pTHX_ rhei *r, state *s, const op_t *o, int want)
{
    may_die(aTHX_ r, s);
    if (o->flags & OPf_MOD)
        return cells_at(aTHX_ r, just(aTHX_ r, WORLD), 0, 0);
    return want == G_LIST ? anything(aTHX_ r) : value(aTHX_ r, ANY);
}

static bool
is_shared_now(const rhei *r, const sub_t *sub)
{
    return sub->times >= MOST_TIMES
           || (sub->times >= TIMES_IF_LARGE
               && r->work - r->had_work > LARGE_WORK);
}

/* A call of what `code` stands for, with these arguments. args NULL: with the
 * @_ that is there. */
static items
call_sub(pTHX_ rhei *r, state *s, atom code, const items *args, const op_t *o,
         int want)
{
    sub_t *sub = r->sub_at[r->atoms[code].b];
    run *of;
    int v;
    const bool places =
        sub->gives_places && o->type == OP_ENTERSUB
        && (o->flags & OPf_MOD
            || (o->private & OPpENTERSUB_INARGS && gives_places(r)));
    const int depth = DEPTH(s);
    const atom name = r->vars[r->args].key;
    const knowledge known = known_now(r, s);
    op_t *const caller = r->caller;
    /* (they are for this call only) */
    const bool share = r->share, is_crowd = r->is_crowd;
    r->share = r->is_crowd = FALSE;
    if (r->telling && !sub->is_c)
        r->telling->fails = TRUE;
    if (sub->is_c)
        return call_c(aTHX_ r, s, o, sub->cv, args);
    if (sub->cannot) {
        give_up(aTHX_ r, "%s, which cannot be read: %s", SvPV_nolen(sub->full),
                SvPV_nolen(sub->cannot));
        s->dead = TRUE;
        return NOTHING;
    }
    if (r->apart && (r->depth || r->in_pieces))
        return not_followed(aTHX_ r, s, o, want);
    if (r->enters)
        r->enters[sub->index] = TRUE;
    const bool is_shared =
        is_shared_now(r, sub) || (share && !sub->is_main && !sub->is_done);
    items gives;
    /* no other call of it is open, so its variables are gone with it */
    bool is_over;
    pin p;
    if (args) {
        /* other subs that this may call get things of their own, if there are
         * few */
        const U32 of_sub = is_crowd ? 1 << 8 : ((U32)sub->index + 2) << 8;
        const atom array = at_op(aTHX_ r, o, ARRAY, of_sub);
        list_t *l = list_of(aTHX_ r, *args);
        U32 i;
        items held;
        /* (a copy, as values get their cells here) */
        l = list_join(aTHX_ r, l, l);
        held = a_list(aTHX_ r, l);
        HOLD(r, p, &held, 1);
        r->atoms[array].taken = TRUE;
        r->atoms[array].passed = !r->atoms[array].leaked;
        make(aTHX_ r, s, array);
        for (i = 0; i < held.first->list->n + 2; i++) {
            entry *e;
            U32 k;
            atom a;
            l = held.first->list;
            e = i < l->n ? &l->at[i] : &l->rest[i - l->n];
            /* perl looks for $+{name} when the sub first reads that argument,
             * and may keep the undef from then */
            if (sub->tree->has_match)
                EACH (r, e->cells, k, a)
                    if (r->atoms[a].how == BY_MATCH
                        && r->atoms[a].b >= ANY_GROUP) {
                        *e = entry_of(of_type(STR | UNDEF));
                        break;
                    }
            if (e->cells || e->v.type) {
                const entry cell = entry_at(
                    alias_of(aTHX_ r, s, e, o, of_sub + 8 + i, i >= l->n));
                l = held.first->list;
                *(i < l->n ? &l->at[i] : &l->rest[i - l->n]) = cell;
            }
        }
        l = held.first->list;
        put_shape(aTHX_ r, s, array, shape_of(aTHX_ r, l));
        LET_GO(r, p);
        keep_name(aTHX_ r, s, name);
        put_name(aTHX_ r, s, name, just(aTHX_ r, array));
    }
    if (sub->tree->has_match)
        keep_name(aTHX_ r, s, MATCHED);
    /* its variables from outside are those of when it was made */
    for (v = 0; v < sub->nsees; v++) {
        const atom outer = r->vars[sub->sees[v]].key;
        const set_t now = without(
            aTHX_ r,
            name_now(r, s,
                     atom_by(aTHX_ r, BY_PART, NAME, code, sub->sees[v])),
            ABSENT);
        /* (none: it was not made on some way that came here) */
        if (!now || now == name_now(r, s, outer))
            continue;
        keep_name(aTHX_ r, s, outer);
        put_name(aTHX_ r, s, outer, now);
    }
    for (of = sub->run; of && (of->want != want || of->f.places != places);
         of = of->up)
        NOOP;
    r->places = places;
    if (!of && !sub->is_main && !sub->is_done && !is_shared)
        sub->times++;
    /* (else perl made it itself, for a call that has a line) */
    if (o->line)
        r->caller = (op_t *)o;
    else if (!caller)
        r->caller = (op_t *)o;
    if (of || is_shared) { /* it is read for other calls too */
        r->caller->fine = TRUE;
        r->caller = NULL;
    }
    is_over = !of;
    for (v = 0; !of && v < sub->nowns; v++) {
        const atom own = r->vars[sub->owns[v]].key;
        const undo *u = s->undo;
        while (u && u->name != own)
            u = u->next;
        /* (a closure that has some of them may be running) */
        const bool is_open = sub->run || u;
        const bool may_stay = !is_open && r->vars[sub->owns[v]].seen;
        if (name_now(r, s, own) ? may_stay && !r->enters
                                : is_shared || !is_open)
            continue;
        is_over = FALSE;
        age_own(aTHX_ r, s, sub->owns[v]);
        keep_name(aTHX_ r, s, own);
        /* In a shared sub it is not known if a call further out is open. If
         * none is, it still has what another sub wrote there, and that one
         * sees what this call leaves. */
        s->undo->maybe = may_stay;
        put_name(aTHX_ r, s, own,
                 may_stay ? blur(aTHX_ r, name_now(r, s, own)) : 0);
    }
    gives = is_shared ? call_shared(aTHX_ r, s, sub, want)
            : of      ? call_again(aTHX_ r, s, sub, of)
                      : read_sub(aTHX_ r, s, sub, want);
    r->caller = caller;
    if (s->dead)
        return NOTHING;
    HOLD(r, p, &gives, 1);
    unwind(aTHX_ r, s, depth);
    if (is_over)
        for (v = 0; v < sub->nowns; v++)
            if (!r->vars[sub->owns[v]].seen)
                put_name(aTHX_ r, s, r->vars[sub->owns[v]].key, 0);
    lose_inner(aTHX_ r, s, sub);
    LET_GO(r, p);
    known_still(aTHX_ r, s, &known);
    return gives;
}

static CV *
state_sub(pTHX_ const var_t *v)
{
    SV *sv = PadARRAY(PadlistARRAY(CvPADLIST(v->outer))[1])[v->slot];
    return sv && SvTYPE(sv) == SVt_PVCV ? (CV *)sv : NULL;
}

/* The sub that a `my sub` leads to. */
static atom atom_of(pTHX_ rhei *r, SV *sv);

static const sub_t *
own_sub(pTHX_ rhei *r, const var_t *v, CV **cv)
{
    CV *its = v->is_state ? state_sub(aTHX_ v) : PadnamePROTOCV(v->pad);
    const sub_t *sub = find_sub(r, its);
    if (!sub)
        give_up(aTHX_ r, "%s, which cannot be found", v->name);
    if (cv)
        *cv = its;
    return sub;
}

static value_t
my_sub(pTHX_ rhei *r, const state *s, int var)
{
    const var_t *v = &r->vars[var];
    value_t f = refs_to(aTHX_ r, name_now(r, s, v->key));
    const sub_t *sub;
    CV *cv;
    atom a;
    if (f.set)
        return f;
    sub = own_sub(aTHX_ r, v, &cv);
    if (!sub)
        return NOTHING_YET;
    if (sub->nsees
        && (!v->is_state || CvCLONE(v->outer) || CvCLONED(v->outer))) {
        give_up(aTHX_ r,
                v->is_state ? "%s, which holds variables of a closure"
                            : "%s, which holds variables that were there "
                              "before the program ran",
                v->name);
        return NOTHING_YET;
    }
    /* (a closure has variables of its own) */
    a = atom_of(aTHX_ r, (SV *)cv);
    return ref_to(aTHX_ r, a == ABSENT ? code_of(aTHX_ r, sub) : a);
}

/* What a rv2cv is for. */
static op_t *
code_kid(op_t *o)
{
    op_t *k = o->first;
    if (k && k->type == OP_NULL && k->was == OP_LIST)
        for (k = k->first; k && k->sibling; k = k->sibling)
            NOOP;
    while (k && k->type == OP_NULL && k->first && !k->first->sibling)
        k = k->first;
    return k;
}

/* A sub that is made here has the variables around it as they are now. */
static value_t
made_here(pTHX_ rhei *r, state *s, atom new, bool again)
{
    const sub_t *sub = r->sub_at[r->atoms[new].b];
    int i;
    r->atoms[new].taken = TRUE;
    /* (one that captures nothing is made once) */
    if (!again && (sub->nsees || !leaf_at(r, s, new)))
        make(aTHX_ r, s, new);
    for (i = 0; i < sub->nsees; i++) {
        const set_t cells = lead(aTHX_ r, s, sub->sees[i]);
        const atom name = atom_by(aTHX_ r, BY_PART, NAME, new, sub->sees[i]);
        mark_taken(r, cells);
        put_name(aTHX_ r, s, name,
                 again ? both(aTHX_ r, name_now(r, s, name), cells) : cells);
    }
    return ref_to(aTHX_ r, new);
}

/* defined &f and exists &f. perl warns of undef there, and no more. */
static type_t
is_there(pTHX_ rhei *r, state *s, op_t *o, op_t *k)
{
    value_t v;
    k = code_kid(k);
    if (!k) {
        no_rule(aTHX_ r, o);
        return NONE;
    }
    if (k->type == OP_GV || k->type == OP_PADCV)
        return BOOL_;
    v = scalar_of(aTHX_ r, s, op(aTHX_ r, s, k));
    if (s->dead || r->gave_up)
        return NONE;
    takes(k, o, look(r, s, v), UNDEFS | (KNOWN & ~kind_as_type(CODE)), 0);
    if (v.type & ~UNDEFS)
        may_die(aTHX_ r, s);
    return v.type & ~UNDEFS ? BOOL_ : FALSE_;
}

/* What stands after & or before ->( ): a name, or anything that gives a
 * reference to a sub. */
static items
code_at(pTHX_ rhei *r, state *s, op_t *k)
{
    if (k->type == OP_GV) {
        const CV *cv = !k->callee                ? NULL
                       : isGV_with_GP(k->callee) ? GvCV((GV *)k->callee)
                                                 : (CV *)k->callee;
        const sub_t *sub = find_sub(r, cv);
        const set_t now = changed_sub(aTHX_ r, s, k->callee);
        if (now) {
            const value_t v = refs_to(aTHX_ r, now);
            /* (one without a body, that perl makes then) */
            return one_value(aTHX_ r, has_atom(r, now, ABSENT)
                                          ? with_type(aTHX_ r, v, WILD)
                                          : v);
        }
        if (!sub)
            sub = sub_in_c(aTHX_ r, cv, FALSE);
        if (!sub) {
            give_up(aTHX_ r,
                    "a reference to a sub that is not of this program");
            return NOTHING;
        }
        return one_value(
            aTHX_ r, ref_to(aTHX_ r, sub->is_c ? code_of(aTHX_ r, sub)
                                               : code_for(aTHX_ r, cv, sub)));
    }
    if (k->type == OP_PADCV)
        return one_value(aTHX_ r, my_sub(aTHX_ r, s, k->var));
    return op(aTHX_ r, s, k);
}

static atom
first_atom(const rhei *r, set_t set)
{
    return r->sets[set].at[0];
}

/* A call of what a value leads to. If that may be several subs, each is a way
 * of its own. */
static const CV *sub_in(pTHX_ HV *stash, SV *name, bool *stub);

static items
call_ref(pTHX_ rhei *r, state *s, op_t *o, op_t *first, op_t *last)
{
    items *each = each_of(aTHX_ r, s, first, last), args = NOTHING, code,
          gave = NOTHING;
    op_t *k;
    pin p;
    set_t to;
    U32 i;
    atom a;
    state *met = NULL;
    const state before = *s;
    const int want = want_of(r, o);
    if (s->dead)
        return NOTHING;
    for (k = first, i = 0; k != last; k = k->sibling, i++) {
        if (k->type != OP_PUSHMARK)
            k->has |= of_list(aTHX_ r, s, read_list(aTHX_ r, s, each[i]));
        append(&args, each[i]);
    }
    HOLD(r, p, &args, 1);
    code = code_at(aTHX_ r, s, last->first);
    LET_GO(r, p);
    if (s->dead || r->gave_up)
        return NOTHING;
    PERL_UNUSED_VAR(before);
    to = last->first->type == OP_GV
             ? changed_sub(aTHX_ r, s, last->first->callee)
             : 0;
    if (!to)
        to = followed(aTHX_ r, s, o, last->first, code,
                      scalar_of(aTHX_ r, s, code), CODE);
    if (s->dead || r->gave_up)
        return NOTHING;
    may_die(aTHX_ r, s);
    if (has_atom(r, to, ABSENT) && last->first->type == OP_GV
        && last->first->callee) {
        const GV *gv = isGV_with_GP(last->first->callee)
                           ? (GV *)last->first->callee
                           : CvGV((CV *)last->first->callee);
        bool stub;
        if (sub_in(aTHX_ GvSTASH(gv), newSVpvs_flags("AUTOLOAD", SVs_TEMP),
                   &stub)) {
            give_up(aTHX_ r, "a call of %s::%s, which AUTOLOAD may get",
                    HvNAME(GvSTASH(gv)), GvNAME(gv));
            return NOTHING;
        }
        if (r->sets[to].n == 1)
            is_lost(aTHX_ r, o, TRUE,
                    Perl_newSVpvf(aTHX_ "Undefined subroutine &%s::%s called",
                                  HvNAME(GvSTASH(gv)), GvNAME(gv)));
    }
    EACH (r, to, i, a)
        if (a != ABSENT) {
            state *way = copy_state(aTHX_ r, s);
            items got;
            o->found = TRUE;
            if (a == WORLD)
                got = unseen(
                    aTHX_ r, way,
                    o->flags & OPf_STACKED
                        ? args
                        : cells_at(aTHX_ r,
                                   cells_in(aTHX_ r, s,
                                            first_atom(
                                                r, lead(aTHX_ r, s, r->args))),
                                   0, 0),
                    o, want);
            else
                got = call_sub(aTHX_ r, way, a,
                               o->flags & OPf_STACKED ? &args : NULL, o, want);
            if (r->gave_up) {
                s->dead = TRUE;
                return NOTHING;
            }
            if (way->dead)
                continue;
            if (!met) {
                met = way;
                gave = got;
            }
            else
                gave = ways_meet(aTHX_ r, met, way, gave, got);
        }
    if (!met) {
        s->dead = TRUE;
        return NOTHING;
    }
    *s = *met;
    may_die(aTHX_ r, s);
    return gave;
}

/* The call has the wrong arguments, always so far. */
/* What perl says in a line. One that says one thing or another is not certain.
 */
static void
complain(pTHX_ rhei *r, op_t *o, SV *text)
{
    if (o->says && strNE(o->says, SvPV_nolen(text)))
        o->differs = TRUE;
    else if (!o->says)
        o->says = SvPV_nolen(keep_text(aTHX_ r, SvREFCNT_inc_simple_NN(text)));
}

/* What is wrong with the call. */
static void
complain_of_call(pTHX_ rhei *r, SV *why, bool has_line)
{
    tell_deed(aTHX_ r, IS_SAID_OF, NULL, NOTHING_YET, why, 0, has_line);
    if (!r->caller)
        return;
    if (has_line && !r->caller->says)
        r->caller->says_line = r->caller->cop_line;
    complain(aTHX_ r, r->caller, why);
}

static void
call_is_fine(pTHX_ rhei *r)
{
    tell_deed(aTHX_ r, IS_FINE, NULL, NOTHING_YET, NULL, 0, FALSE);
    if (r->caller)
        r->caller->fine = TRUE;
}

static void
call_has_line(pTHX_ rhei *r, line_t line)
{
    if (!line)
        return;
    tell_deed(aTHX_ r, HAS_LINE, NULL, NOTHING_YET, NULL, line, FALSE);
    if (r->caller)
        r->caller->says_line = line;
}

static void
wrong_call(pTHX_ rhei *r, state *s, SV *why)
{
    if (why)
        complain_of_call(aTHX_ r, why, TRUE);
    may_die(aTHX_ r, s);
    s->dead = TRUE;
}

/* A variable of a signature gets its value. No argument: ABSENT is in the set
 * until its default was asked for. */
static void
parameter(pTHX_ rhei *r, state *s, const op_t *o, int var, value_t v,
          bool may_miss)
{
    const op_t *const was = r->written;
    set_t cells;
    if (var < 0)
        return;
    r->written = o; /* (its value comes at once) */
    open_my(aTHX_ r, s, o, var);
    r->written = was;
    cells = lead(aTHX_ r, s, var);
    if (may_miss) { /* then another sub finds it empty until it has one */
        if (v.type & UNSET)
            v.type |= UNDEF;
        v.type |= UNSET;
        v.set = both(aTHX_ r, v.set, just(aTHX_ r, ABSENT));
    }
    write_cells(aTHX_ r, s, cells, v);
}

/* A signature takes the arguments from @_, as copies. */
/* perl names five, and then has three dots. */
static void
one_more_name(pTHX_ SV *names, SV *name, U32 *n)
{
    ++*n;
    if (*n <= 5)
        Perl_sv_catpvf(aTHX_ names, "%s'%" SVf "'", *n > 1 ? ", " : "",
                       SVfARG(name));
    else if (*n == 6)
        sv_catpvs(names, ", ...");
}

static void
signature(pTHX_ rhei *r, state *s, const op_t *o)
{
    const signature_t *sig = o->sig;
    items held[2];
    list_t *l;
    U32 i, k;
    pin p;
    const char *slurpy = sig->slurpy ? &sig->slurpy : sig->nnamed ? "%" : NULL;
    const SV *name = r->here->full;
    held[0] =
        settle(aTHX_ r, s, elements_of(aTHX_ r, s, lead(aTHX_ r, s, r->args)));
    l = read_list(aTHX_ r, s, held[0]);
    if (!l->more && l->n < sig->least) {
        wrong_call(aTHX_ r, s,
                   sv_2mortal(Perl_newSVpvf(
                       aTHX_ "Too few arguments for subroutine '%" SVf
                             "' (got %u; expected %s%u)",
                       SVfARG(name), (unsigned)l->n,
                       slurpy || sig->least < sig->n ? "at least " : "",
                       (unsigned)sig->least)));
        return;
    }
    if (l->always > sig->n && !slurpy) {
        wrong_call(
            aTHX_ r, s,
            sv_2mortal(Perl_newSVpvf(
                aTHX_ "Too many arguments for subroutine '%" SVf
                      "' (got %u; expected %s%u)",
                SVfARG(name), (unsigned)l->always,
                sig->least < sig->n ? "at most " : "", (unsigned)sig->n)));
        return;
    }
    if (slurpy && *slurpy == '%' && l->always > sig->n
        && list_from(aTHX_ r, l, sig->n)->parity == 2) {
        wrong_call(
            aTHX_ r, s,
            sv_2mortal(Perl_newSVpvf(
                aTHX_ "Odd name/value argument for subroutine '%" SVf "'",
                SVfARG(name))));
        return;
    }
    may_die(aTHX_ r, s);
    held[0] = a_list(aTHX_ r, l);
    held[1] = NOTHING;
    HOLD(r, p, held, 2);
    for (i = 0; i < sig->n; i++) {
        value_t v = NOTHING_YET;
        l = held[0].first->list;
        if (i < l->n)
            v = l->at[i].v;
        else if (l->more)
            v = l->rest[(i - l->n) & 1].v;
        parameter(aTHX_ r, s, o, sig->vars[i], v,
                  i >= sig->least && i >= l->always);
    }
    l = held[0].first->list;
    {
        list_t *tail = list_from(aTHX_ r, l, i);
        const bool is_hash = slurpy && *slurpy == '%';
        if (l->n <= i && !l->more)
            tail->always = 0;
        /* perl looked */
        if (is_hash && tail->parity == 3)
            tail->parity = 1;
        held[0] = a_list(aTHX_ r, tail);
    }
    if (sig->nnamed) {
        const atom all = make(aTHX_ r, s, at_op(aTHX_ r, o, HASH, 0));
        SV *names = sv_newmortal();
        const shape *h;
        U32 wrong = 0;
        /* exact: perl's text is known */
        bool dies = FALSE, exact = TRUE;
        sv_setpvs(names, "");
        /* those that it does not know, in the order in which they are given */
        if (!sig->slurpy) {
            const list_t *tail = held[0].first->list;
            exact = tail->n == tail->always && !tail->more;
            for (k = 0; k < tail->n; k += 2) {
                set_t texts;
                U32 j;
                if (!known_texts(aTHX_ r, tail->at[k].v, &texts)
                    || r->sets[texts].n != 1) {
                    exact = FALSE;
                    continue;
                }
                for (j = 0; j < sig->nnamed
                            && sig->named[j].name != r->sets[texts].at[0];
                     j++)
                    NOOP;
                if (j == sig->nnamed)
                    one_more_name(aTHX_ names,
                                  r->atoms[r->sets[texts].at[0]].text, &wrong);
            }
        }
        put_pairs(aTHX_ r, s, just(aTHX_ r, all), &held[0]);
        if (wrong && exact) {
            wrong_call(
                aTHX_ r, s,
                sv_2mortal(Perl_newSVpvf(
                    aTHX_ "Unrecognized named parameter%s %" SVf
                          " to subroutine '%" SVf "'",
                    wrong > 1 ? "s" : "", SVfARG(names), SVfARG(name))));
            LET_GO(r, p);
            return;
        }
        sv_setpvs(names, "");
        wrong = 0;
        for (k = 0; k < sig->nnamed; k++) {
            const named_t *one = &sig->named[k];
            const set_t cells = cells_of_part(aTHX_ r, s, all, one->name);
            const set_t there = without(aTHX_ r, cells, ABSENT);
            if (one->required && !there)
                one_more_name(aTHX_ names, r->atoms[one->name].text, &wrong);
            if (one->required && there && cells != there)
                exact = FALSE;
            parameter(aTHX_ r, s, o, one->var, contents(aTHX_ r, s, there),
                      !one->required && cells != there);
            put_part(aTHX_ r, s, all, one->name, just(aTHX_ r, ABSENT));
        }
        h = parts(r, s, all);
        if (!sig->slurpy)
            for (k = 0; k < h->n; k++)
                if (!has_atom(r, h->at[k].cells, ABSENT)) {
                    dies = TRUE;
                    exact = FALSE;
                }
        if (wrong || dies) {
            wrong_call(
                aTHX_ r, s,
                exact ? sv_2mortal(Perl_newSVpvf(
                            aTHX_ "Missing required named parameter%s %" SVf
                                  " to subroutine '%" SVf "'",
                            wrong > 1 ? "s" : "", SVfARG(names), SVfARG(name)))
                      : NULL);
            LET_GO(r, p);
            return;
        }
        if (sig->slurpy == '@') {
            const list_t *tail = held[0].first->list;
            held[0] = tail->n || tail->more
                          ? any_number(aTHX_ r, list_any(aTHX_ r, tail))
                          : NOTHING;
        }
        else
            held[0] =
                settle(aTHX_ r, s, pairs_of(aTHX_ r, s, just(aTHX_ r, all)));
    }
    /* (else that is up to $self) */
    if (!r->here->is_method)
        call_is_fine(aTHX_ r);
    if (sig->rest >= 0) {
        set_t to;
        open_my(aTHX_ r, s, o, sig->rest);
        to = lead(aTHX_ r, s, sig->rest);
        clear_container(aTHX_ r, s, to);
        if (held[0].first) {
            if (sig->slurpy == '%')
                put_pairs(aTHX_ r, s, to, &held[0]);
            else
                push_list(aTHX_ r, s, to, list_of(aTHX_ r, held[0]));
        }
    }
    LET_GO(r, p);
}

/* $x = ..., $x //= ... and $x ||= ... in a signature. */
static void
default_value(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *store = o->first;
    set_t cells;
    value_t v, has, less;
    state *given;
    bool missing;
    U32 i;
    atom a;
    if (!store || store->type != OP_PARAMSTORE || !store->first
        || store->sibling || o->var < 0) {
        no_rule(aTHX_ r, o);
        return;
    }
    cells = lead(aTHX_ r, s, o->var);
    v = contents(aTHX_ r, s, cells);
    missing = has_atom(r, v.set, ABSENT);
    v.set = without(aTHX_ r, v.set, ABSENT);
    if (missing)
        v = limit(aTHX_ r, v, ~(type_t)UNSET);
    has = v;
    if (o->private & OPpARG_IF_UNDEF)
        has = limit(aTHX_ r, v, ~(type_t)UNDEFS);
    if (o->private & OPpARG_IF_FALSE)
        has = that_is(aTHX_ r, v, TRUE, TRUE);
    less = o->private & OPpARG_IF_UNDEF   ? limit(aTHX_ r, v, UNDEFS)
           : o->private & OPpARG_IF_FALSE ? that_is(aTHX_ r, v, FALSE, TRUE)
                                          : NOTHING_YET;
    given = copy_state(aTHX_ r, s);
    if (!has.type)
        given->dead = TRUE;
    if (!missing && !less.type)
        s->dead = TRUE;
    EACH (r, cells, i, a) {
        put_value(aTHX_ r, given, a, has);
        put_value(aTHX_ r, s, a,
                  missing ? with_type(aTHX_ r, less, UNSET) : less);
    }
    if (!s->dead) {
        const items is = op(aTHX_ r, s, store->first);
        if (!s->dead)
            write_cells(aTHX_ r, s, lead(aTHX_ r, s, o->var),
                        scalar_of(aTHX_ r, s, is));
    }
    meet(aTHX_ r, &s, given);
}

static void
look_at_class(pTHX_ rhei *r, state *s, SV *name, set_t things, bool any);

/* ---- files, and what else is outside of the program */

/* A handle, by its name or in a value. If it is made here, a variable without
 * one gets it. */
static void
use_handle(pTHX_ rhei *r, state *s, op_t *o, op_t *k, bool is_made)
{
    GV *gv = k->type == OP_GV && k->callee && isGV_with_GP(k->callee)
                 ? (GV *)k->callee
                 : NULL;
    if (k->type == OP_RV2GV && k->first && k->first->type == OP_GV
        && k->first->callee && isGV_with_GP(k->first->callee))
        gv = (GV *)k->first->callee;
    if (gv || k->type == OP_GV) {
        if (gv && GvIO(gv) && SvRMAGICAL((SV *)GvIOp(gv))
            && mg_find((SV *)GvIOp(gv), PERL_MAGIC_tiedscalar))
            give_up(aTHX_ r, "%s, which is tied", GvNAME(gv));
        return;
    }
    if (k->type == OP_RV2GV && k->first)
        k = k->first;
    if (is_made && is_target(k)) {
        items is = target_of(aTHX_ r, s, k);
        value_t v;
        if (s->dead || r->gave_up)
            return;
        v = scalar_of(aTHX_ r, s, is);
        if (v.type & UNDEFS) {
            const atom new = at_op(aTHX_ r, o, GLOB_, 1);
            r->atoms[new].taken = TRUE;
            make(aTHX_ r, s, new);
            write_item(aTHX_ r, s, is.last,
                       join(aTHX_ r, limit(aTHX_ r, v, ~(type_t)UNDEFS),
                            ref_to(aTHX_ r, new)));
        }
    }
    else
        op(aTHX_ r, s, k);
    may_die(aTHX_ r, s);
}

/* What an op gives that has a handle first. The rest are strings or numbers,
 * by the letters of `takes`. */
static bool
with_handle(pTHX_ rhei *r, state *s, op_t *o, const char *kinds, bool is_made)
{
    op_t *k = o->first;
    items *is;
    int n = 0;
    bool only_reads;
    if (k && (k->type == OP_PUSHMARK || (k->type == OP_NULL && !k->first)))
        k = k->sibling;
    if (!k)
        return TRUE;
    use_handle(aTHX_ r, s, o, k, is_made);
    if (s->dead || r->gave_up)
        return FALSE;
    k = k->sibling;
    {
        set_t texts;
        only_reads =
            k && known_texts(aTHX_ r, k->constant, &texts)
            && r->sets[texts].n == 1
            && SvPV_nolen(r->atoms[r->sets[texts].at[0]].text)[0] == '<';
    }
    is = each_of(aTHX_ r, s, k, NULL);
    if (s->dead)
        return FALSE;
    for (; k; k = k->sibling, is++) {
        const list_t *l = read_list(aTHX_ r, s, *is);
        const type_t t = of_list(aTHX_ r, s, l) | MAYBE_NONE(l);
        /* what is written goes to a variable */
        if (o->type == OP_OPEN && ++n == 2 && !only_reads
            && t & (WILD | KNOWN)) {
            give_up(aTHX_ r, "open on a reference");
            return FALSE;
        }
        /* (or it was not read, but undef is "" then) */
        if (*kinds == 'w') {
            if (is->last)
                write_item(aTHX_ r, s, is->last,
                           with_type(aTHX_ r,
                                     limit(aTHX_ r, scalar_of(aTHX_ r, s, *is),
                                           ~(type_t)UNDEFS),
                                     STR));
        }
        else if (*kinds
                 && !(o->type == OP_OPEN && k->type == OP_UNDEF && !k->first))
            takes(k, o, t,
                  *kinds == 'n'
                      ? NOT_A_NUMBER
                      : NOT_A_STRING
                            & ~(type_t)(only_reads && n == 2 ? REFS : NONE),
                  *kinds == 'n'
                      ? MAYBE_NUMBER
                      : MAYBE_STRING); /* (undef: a file without a name) */
        if (*kinds == 'n')
            converted(aTHX_ r, s, *is);
        if (*kinds && kinds[1] != '*')
            kinds++;
    }
    may_die(aTHX_ r, s);
    return !s->dead;
}

/* <> may go on to the next file. */
static void
next_file(pTHX_ rhei *r, state *s)
{
    int i;
    for (i = 0; i < r->nvars; i++)
        if (r->vars[i].gv && r->vars[i].gv == PL_argvgv
            && r->vars[i].reached) {
            const set_t to = lead(aTHX_ r, s, i);
            U32 n;
            atom a;
            if (r->vars[i].name[0] == '$')
                write_cells(aTHX_ r, s, to,
                            with_type(aTHX_ r, contents(aTHX_ r, s, to), STR));
            else if (r->vars[i].name[0] == '@')
                EACH (r, to, n, a)
                    if (a != WORLD && a != ABSENT)
                        lose_any(aTHX_ r, s, a);
        }
}

/* <$fh>. That of ARGV takes the names of the files out of @ARGV. */
static items
read_line(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *k = o->first;
    value_t v = of_type(STR);
    if (!k)
        return NOTHING;
    use_handle(aTHX_ r, s, o, k, FALSE);
    if (s->dead || r->gave_up)
        return NOTHING;
    if (k->type != OP_GV || (GV *)k->callee == PL_argvgv)
        next_file(aTHX_ r, s);
    if (want_of(r, o) == G_LIST)
        return any_number(aTHX_ r, entry_of(v));
    return result(aTHX_ r, s, o, with_type(aTHX_ r, v, UNDEF));
}

static items
file_rule(pTHX_ rhei *r, state *s, op_t *o)
{
    const bool is_list = want_of(r, o) == G_LIST;
    op_t *k = o->first;
    items is;
    switch (o->type) {
    case OP_OPEN:
    case OP_SYSOPEN:
    case OP_OPEN_DIR:
        return with_handle(aTHX_ r, s, o, o->type == OP_SYSOPEN ? "snn" : "s*",
                           TRUE)
                   ? value(aTHX_ r, INT | BOOL_ | UNDEF)
                   : NOTHING;
    case OP_EOF:
        if (o->flags & OPf_SPECIAL)
            next_file(aTHX_ r, s); /* eof() */
        /* FALLTHROUGH */
    case OP_CLOSE:
    case OP_CLOSEDIR:
    case OP_BINMODE:
    case OP_SEEK:
    case OP_SYSSEEK:
    case OP_TRUNCATE:
    case OP_FLOCK:
    case OP_REWINDDIR:
    case OP_SEEKDIR:
        return with_handle(aTHX_ r, s, o, o->type == OP_BINMODE ? "s" : "nn",
                           FALSE)
                   ? result(aTHX_ r, s, o, of_type(STR | BOOL_ | INT | UNDEF))
                   : NOTHING;
    case OP_FILENO:
    case OP_TELL:
    case OP_TELLDIR:
    case OP_GETC:
    case OP_SYSWRITE:
        return with_handle(aTHX_ r, s, o, "snn", FALSE)
                   ? result(aTHX_ r, s, o,
                            of_type(o->type == OP_TELL ? INT : STR | UNDEF))
                   : NOTHING;
    case OP_READ:
    case OP_SYSREAD:
        return with_handle(aTHX_ r, s, o, "wnn", FALSE)
                   ? value(aTHX_ r, INT | UNDEF)
                   : NOTHING;
    case OP_READDIR:
        if (!with_handle(aTHX_ r, s, o, "", FALSE))
            return NOTHING;
        return is_list ? any_number(aTHX_ r, entry_of(of_type(STR)))
                       : value(aTHX_ r, STR | UNDEF);
    case OP_SELECT: /* perl gives the name of the last one, or the glob */
        return with_handle(aTHX_ r, s, o, "", FALSE)
                   ? value(aTHX_ r, STR | WILD | UNDEF)
                   : NOTHING;
    case OP_STAT:
    case OP_LSTAT:
        if (k && !with_handle(aTHX_ r, s, o, "", FALSE))
            return NOTHING;
        return is_list ? any_number(aTHX_ r, entry_of(of_type(INT | STR)))
                       : value(aTHX_ r, BOOL_);
    case OP_GLOB:
    case OP_BACKTICK:
        for (; k; k = k->sibling) {
            if (k->type == OP_PUSHMARK || k->type == OP_GV
                || (k->type == OP_NULL && !k->first))
                continue;
            is = op(aTHX_ r, s, k);
            if (s->dead)
                return NOTHING;
            taken(aTHX_ r, s, k, o, is, NOT_A_STRING, MAYBE_STRING);
        }
        return is_list ? any_number(aTHX_ r, entry_of(of_type(STR)))
                       : result(aTHX_ r, s, o, of_type(STR | UNDEF));
    default: /* -e and its like */
        if (k && k->type != OP_GV) {
            is = op(aTHX_ r, s, k);
            if (s->dead)
                return NOTHING;
            if (!(o->private & OPpFT_STACKED))
                taken(aTHX_ r, s, k, o, is, UNDEFS,
                      MAYBE_STRING | WILD | KNOWN);
        }
        return result(aTHX_ r, s, o,
                      of_type(UNDEF | BOOL_ | INT
                              | (o->type == OP_FTSIZE || o->type == OP_FTMTIME
                                         || o->type == OP_FTATIME
                                         || o->type == OP_FTCTIME
                                     ? NUM
                                     : NONE)));
    }
}

/* try and catch. A finally block is as one of defer. */
static items
try_block(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *body = o->first ? o->first->sibling : NULL,
         *caught = body ? body->sibling : NULL;
    const int depth = DEPTH(s);
    items ways[2];
    state *other;
    frame f;
    pin p;
    if (!caught || caught->type != OP_CATCH || caught->var < 0) {
        no_rule(aTHX_ r, o);
        return NOTHING;
    }
    if (o->has_match)
        keep_name(aTHX_ r, s, MATCHED);
    Zero(&f, 1, frame);
    f.kind = EVAL;
    f.is_try = TRUE;
    f.up = r->frame;
    f.depth = DEPTH(s);
    r->frame = &f;
    r->catching++;
    ways[0] = statements(aTHX_ r, s, body->first);
    ways[0] = one_of(aTHX_ r, &s, &ways[0], 1);
    HOLD(r, p, ways, 1);
    unwind(aTHX_ r, s, f.depth);
    LET_GO(r, p);
    r->catching--;
    r->frame = f.up;
    other = f.dies ? f.dies : dead_state(aTHX_ r);
    HOLD(r, p, ways, 1);
    if (!other->dead && !r->gave_up) {
        open_my(aTHX_ r, other, caught, caught->var);
        write_cells(
            aTHX_ r, other, lead(aTHX_ r, other, caught->var),
            join(aTHX_ r, content(aTHX_ r, other, WORLD), of_type(ANY)));
    }
    ways[1] = other->dead ? NOTHING
                          : block_of(aTHX_ r, other, caught->first, NO_SCOPE);
    ways[1] = one_of(aTHX_ r, &other, &ways[1], 1);
    LET_GO(r, p);
    HOLD(r, p, ways, 2);
    unwind(aTHX_ r, other, f.depth);
    ways[0] = ways_meet(aTHX_ r, s, other, ways[0], ways[1]);
    LET_GO(r, p);
    HOLD(r, p, ways, 1);
    unwind(aTHX_ r, s, depth);
    LET_GO(r, p);
    return s->dead ? NOTHING : ways[0];
}

/* ---- subs that are written in C, and a few in Perl that look at more than a
 * program can say, by their names */

/* takes: a letter for each argument, or a * for all that come: n a number, s a
 * string, a anything, w it is written, W the same if another one follows. how:
 * what comes back. = is `gives`, e one of the elements, l any of them, ? any
 * number of `gives`, f and so on: see run_c_sub. */
typedef struct {
    const char *name, *takes;
    char how;
    type_t gives;
} c_sub;

static items
unseen(pTHX_ rhei *r, state *s, items args, const op_t *o, int want);

/* Is this package here, with a sub? main always is. */
static bool
has_subs(pTHX_ HV *stash)
{
    HE *e;
    if (stash == PL_defstash)
        return TRUE;
    hv_iterinit(stash);
    while ((e = hv_iternext(stash)))
        if (isGV_with_GP(HeVAL(e))
                ? GvCV((GV *)HeVAL(e)) && !GvCVGEN((GV *)HeVAL(e))
                : SvROK(HeVAL(e)))
            return TRUE;
    return FALSE;
}

/* What perl says where there is no such method. It is not certain if that is
 * only so for one of several. */
static void
is_lost(pTHX_ rhei *r, op_t *o, bool is_certain, SV *what)
{
    if (!is_certain || (o->lost && strNE(o->lost, SvPVX(what))))
        o->found = TRUE;
    if (!o->lost)
        o->lost = SvPVX(keep_text(aTHX_ r, what));
    else
        SvREFCNT_dec(what);
}

/* gv: its name in the call, for one of Carp that is not read yet. */
static void throw(pTHX_ rhei * r, value_t v);

static const c_sub *
c_sub_of(pTHX_ const CV *cv, GV *gv)
{
    static const c_sub ALL[] = {
        {"List::Util::sum", "n*", '+', UNDEF},
        {"List::Util::sum0", "n*", '+', INT},
        {"List::Util::product", "n*", '+', INT},
        {"List::Util::min", "n*", 'e', NONE},
        {"List::Util::max", "n*", 'e', NONE},
        {"List::Util::minstr", "s*", 'e', NONE},
        {"List::Util::maxstr", "s*", 'e', NONE},
        {"List::Util::uniq", "a*", 'u', NONE},
        {"List::Util::uniqstr", "s*", 'u', STR},
        {"List::Util::uniqnum", "n*", 'u', INT},
        {"List::Util::uniqint", "n*", 'u', INT},
        {"List::Util::shuffle", "a*", 'o', NONE},
        {"List::Util::sample", "na*", 'l', NONE},
        {"List::Util::head", "na*", 'l', NONE},
        {"List::Util::tail", "na*", 'l', NONE},
        {"List::Util::pairs", "a*", 'p', NONE},
        {"List::Util::pairkeys", "a*", 'k', NONE},
        {"List::Util::pairvalues", "a*", 'v', NONE},
        {"List::Util::first", "", 'f', NONE},
        {"List::Util::any", "", 'b', BOOL_},
        {"List::Util::all", "", 'b', BOOL_},
        {"List::Util::none", "", 'b', BOOL_},
        {"List::Util::notall", "", 'b', BOOL_},
        {"List::Util::reduce", "", 'r', NONE},
        {"List::Util::reductions", "", 'R', NONE},
        {"Scalar::Util::looks_like_number", "a", '=', BOOL_},
        {"Scalar::Util::dualvar", "ns", '=', DUAL | STR | FALSE_},
        {"Scalar::Util::isdual", "a", '=', BOOL_},
        {"Scalar::Util::isvstring", "a", '=', BOOL_},
        {"Scalar::Util::readonly", "a", '=', INT},
        {"Scalar::Util::tainted", "a", '=', INT | BOOL_},
        {"Scalar::Util::openhandle", "a", 'e', UNDEF},
        {"Carp::croak", "a*", 'd', NONE},
        {"Carp::confess", "a*", 'd', NONE},
        {"Carp::carp", "a*", '=', BOOL_ | INT},
        {"Carp::cluck", "a*", '=', BOOL_ | INT},
        {"Carp::longmess", "a*", '=', STR},
        {"Carp::shortmess", "a*", '=', STR},
        {"warnings::enabled", "a*", '=', BOOL_ | INT | UNDEF},
        {"warnings::warnif", "a*", '=', UNDEF | BOOL_ | INT},
        {"warnings::warn", "a*", '=', UNDEF | BOOL_ | INT},
        {"POSIX::floor", "n", '=', INT | INF_ | NAN_},
        {"POSIX::ceil", "n", '=', INT | INF_ | NAN_},
        {"POSIX::fmod", "nn", '=', INT | FLOAT},
        {"POSIX::strftime", "sn*", '=', STR},
        {"POSIX::mktime", "n*", '=', INT | UNDEF},
        {"builtin::trim", "s", '=', STR},
        {"builtin::created_as_number", "a", '=', BOOL_},
        {"builtin::created_as_string", "a", '=', BOOL_},
        {"builtin::is_inf", "n", '=', BOOL_},
        {"builtin::is_nan", "n", '=', BOOL_},
        {"builtin::inf", "", '=', INF_},
        {"builtin::nan", "", '=', NAN_},
        {"builtin::true", "", '=', TRUE_},
        {"builtin::false", "", '=', FALSE_},
        {"builtin::indexed", "a*", 'i', NONE},
        {"utf8::is_utf8", "a", '=', BOOL_},
        {"utf8::valid", "a", '=', BOOL_},
        {"utf8::decode", "w", '=', BOOL_},
        {"utf8::encode", "w", '=', UNDEF},
        {"utf8::upgrade", "w", '=', INT},
        {"utf8::downgrade", "wa", '=', BOOL_},
        {"Cwd::getcwd", "", '=', STR | UNDEF},
        {"Cwd::cwd", "", '=', STR | UNDEF},
        {"Cwd::fastcwd", "", '=', STR | UNDEF},
        {"Cwd::abs_path", "s", '=', STR | UNDEF},
        {"File::Spec::Unix::canonpath", "aa", '=', STR | UNDEF},
        {"File::Spec::Unix::_fn_canonpath", "a", '=', STR | UNDEF},
        {"File::Spec::Unix::catdir", "a*", '=', STR},
        {"File::Spec::Unix::_fn_catdir", "a*", '=', STR},
        {"File::Spec::Unix::catfile", "a*", '=', STR},
        {"File::Spec::Unix::_fn_catfile", "a*", '=', STR},
        {"version::new", "a*", '=', ANY},
        {"version::parse", "a*", '=', ANY},
        {"version::declare", "a*", '=', ANY},
        {"version::qv", "a*", '=', ANY},
        {"version::normal", "a*", '=', STR},
        {"version::numify", "a*", '=', STR | NUM | INT},
        {"version::stringify", "a*", '=', STR},
        {"version::is_alpha", "a*", '=', BOOL_},
        {"version::is_qv", "a*", '=', BOOL_},
        {"version::vcmp", "a*", '=', INT},
        {"Getopt::Long::GetOptions", "a*", 'g', BOOL_ | INT},
        {"Getopt::Long::Configure", "a*", '=', ANY},
        {"Getopt::Std::getopts", "a*", 'g', BOOL_ | INT},
        {"Pod::Usage::pod2usage", "a*", '=', ANY},
        {"Data::Dumper::Dumper", "a*", '=', STR},
        {"Storable::dclone", "a", '=', ANY},
        {"Encode::encode", "aWa", '=', STR | UNDEF},
        {"Encode::decode", "aWa", '=', STR | UNDEF},
        {"Symbol::gensym", "", 'G', NONE},
        {"IO::Handle::autoflush", "a*", '=',
         INT}, /* (it has an object whose DESTROY does the work) */
        {"Encode::decode_utf8", "Wa", '=', STR | UNDEF},
        {"Encode::encode_utf8", "a", '=', STR | UNDEF},
        {"Time::HiRes::time", "", '=', INT | NUM},
        {"Time::HiRes::sleep", "n", '=', INT | NUM},
        {"Time::HiRes::usleep", "n", '=', INT | NUM},
        {"Time::HiRes::constant", "s", '?', STR | INT | UNDEF},
        {"Internals::V", "", '?', STR | INT | UNDEF},
        {"mro::get_linear_isa", "aa", '=', ANY},
        {"MIME::Base64::encode_base64", "ss", '=', STR},
        {"MIME::Base64::decode_base64", "s", '=', STR},
        {"Digest::MD5::md5", "s*", '=', STR},
        {"Digest::MD5::md5_hex", "s*", '=', STR},
        {"Digest::MD5::md5_base64", "s*", '=', STR},
        {"Digest::SHA::sha1_hex", "s*", '=', STR},
        {"Digest::SHA::sha256_hex", "s*", '=', STR},
        {"Digest::SHA::sha512_hex", "s*", '=', STR}};
    const bool is_there = cv && (CvISXSUB(cv) || CvROOT(cv));
    const char *pack;
    unsigned i;
    if (is_there)
        gv = CvGV(cv);
    pack = gv && GvSTASH(gv) ? HvNAME(GvSTASH(gv)) : NULL;
    if (!pack || (!is_there && strNE(pack, "Carp"))
        || (is_there && !CvISXSUB(cv) && strNE(pack, "Carp")
            && strNE(pack, "warnings") && strNE(pack, "Cwd")
            && strnNE(pack, "Getopt::", 8) && strNE(pack, "Pod::Usage")
            && strNE(pack, "Symbol") && strNE(pack, "IO::Handle")
            && strNE(pack, "Data::Dumper")))
        return NULL;
    for (i = 0; i < C_ARRAY_LENGTH(ALL); i++) {
        const STRLEN n = strlen(pack);
        if (strnEQ(ALL[i].name, pack, n) && strnEQ(ALL[i].name + n, "::", 2)
            && strEQ(ALL[i].name + n + 2, GvNAME(gv)))
            return &ALL[i];
    }
    return NULL;
}

/* Those at even positions, or at odd ones. */
static entry
half_of(pTHX_ rhei *r, const list_t *l, U32 which)
{
    entry e = l->more ? l->rest[(l->n + which) & 1] : NO_ENTRY;
    U32 i;
    for (i = which; i < l->n; i += 2)
        e = join_entries(aTHX_ r, &e, &l->at[i]);
    return e;
}

/* One item, which may still be a variable. */
static items
one_entry(pTHX_ rhei *r, entry e)
{
    items is = NOTHING;
    add_item(aTHX_ r, &is)->e = e;
    return is;
}

/* reduce: $a is what came out so far, and $b the next one. */
static value_t
reduce_list(
    pTHX_ rhei *r, state *s, op_t *o, atom by, items over,
    bool has_all) /* has_all: what each round gives, and the first one */
{
    const atom so_far = at_op(aTHX_ r, o, CELL, 4);
    const int depth = DEPTH(s);
    list_t *l = list_of(aTHX_ r, over);
    value_t first, came;
    state *top;
    entry rest;
    bool grew;
    pin p;
    if (!l->n && !l->more)
        return of_type(UNDEF);
    {
        const entry e = list_at(aTHX_ r, l, 0);
        first = read_entry(aTHX_ r, s, &e);
    }
    if (l->n == 1 && !l->more)
        return l->always ? first : with_type(aTHX_ r, first, UNDEF);
    HOLD(r, p, &over, 1);
    make(aTHX_ r, s, so_far);
    r->atoms[so_far].taken = TRUE;
    put_value(aTHX_ r, s, so_far, first);
    keep_name(aTHX_ r, s, r->vars[o->more[0]].key);
    keep_name(aTHX_ r, s, r->vars[o->more[1]].key);
    put_name(aTHX_ r, s, r->vars[o->more[0]].key, just(aTHX_ r, so_far));
    top = copy_state(aTHX_ r, s);
    do {
        state *turn = copy_state(aTHX_ r, top);
        items is;
        l = list_of(aTHX_ r, over);
        rest = list_any(aTHX_ r, list_from(aTHX_ r, l, 1));
        put_name(aTHX_ r, turn, r->vars[o->more[1]].key,
                 alias_of(aTHX_ r, turn, &rest, o, 5, TRUE));
        is = call_sub(aTHX_ r, turn, by, NULL, o, G_SCALAR);
        came = turn->dead ? NOTHING_YET : scalar_of(aTHX_ r, turn, is);
        if (!turn->dead)
            write_cells(aTHX_ r, turn, just(aTHX_ r, so_far), came);
        unwind(aTHX_ r, turn, depth + 2);
        grew = meet_again(aTHX_ r, &top, turn);
    } while (grew && !r->gave_up);
    *s = *top;
    /* the last round has seen all that the others gave */
    first = l->always > 1 && !has_all ? came : content(aTHX_ r, s, so_far);
    if (l->always > 1 && !came.type)
        s->dead = TRUE;
    LET_GO(r, p);
    unwind(aTHX_ r, s, depth);
    return list_of(aTHX_ r, over)->always ? first
                                          : with_type(aTHX_ r, first, UNDEF);
}

/* GetOptions and getopts write strings and numbers to what they are given, and
 * take what they read out of @ARGV. */
static void
get_options(pTHX_ rhei *r, state *s, op_t *o, items all)
{
    const list_t *l = list_of(aTHX_ r, all);
    value_t v, some = of_type(STR | NUM | INT);
    bool is_simple = TRUE;
    set_t to = 0;
    U32 i, k;
    atom a;
    CV *help = get_cv("main::HELP_MESSAGE", 0),
       *version = get_cv("main::VERSION_MESSAGE", 0);
    if ((help && CvROOT(help)) || (version && CvROOT(version))) {
        give_up(aTHX_ r, "a sub that Getopt::Std may call");
        return;
    }
    for (i = 0; (int)i < r->nvars; i++)
        if (r->vars[i].gv && r->vars[i].reached
            && strnEQ(r->vars[i].name + 1, "opt_", 4)) {
            const set_t cells =
                r->vars[i].name[0] == '$' ? lead(aTHX_ r, s, (int)i) : 0;
            if (!cells) {
                give_up(aTHX_ r, "%s, which an option may set",
                        r->vars[i].name);
                return;
            }
            /* (WORLD: so a write adds) */
            write_cells(aTHX_ r, s, both(aTHX_ r, cells, just(aTHX_ r, WORLD)),
                        some);
        }
    for (i = 0; i < l->n + 2; i++) {
        const entry *e = i < l->n ? &l->at[i] : &l->rest[i - l->n];
        set_t texts;
        if (!e->cells && !e->v.type)
            continue;
        v = read_entry(aTHX_ r, s, e);
        to = both(aTHX_ r, to, texts_only(aTHX_ r, v.set, FALSE));
        if (v.type & (WILD | GLOB)
            || !known_texts(aTHX_ r, limit(aTHX_ r, v, ~(type_t)REFS), &texts))
            is_simple = FALSE;
        else
            EACH (r, texts, k, a)
                if (last_in(aTHX_ r->atoms[a].text, "@")
                    || last_in(aTHX_ r->atoms[a].text, "%"))
                    is_simple = FALSE; /* it makes an array or a hash */
    }
    EACH (r, to, i, a)
        if (r->atoms[a].kind != CELL && r->atoms[a].kind != ARRAY
            && r->atoms[a].kind != HASH)
            is_simple = FALSE;
        else if (contents(aTHX_ r, s,
                          r->atoms[a].kind == CELL ? just(aTHX_ r, a)
                                                   : cells_in(aTHX_ r, s, a))
                     .type
                 & (REFS | GLOB))
            is_simple = FALSE;
    if (!is_simple)
        unseen(aTHX_ r, s, all, o, G_SCALAR);
    else
        EACH (r, to, i, a) {
            if (r->atoms[a].kind == CELL)
                write_cells(aTHX_ r, s, just(aTHX_ r, a),
                            join(aTHX_ r, content(aTHX_ r, s, a), some));
            else if (r->atoms[a].kind == ARRAY)
                push_value(aTHX_ r, s, a, some, FALSE);
            else
                put_pair(aTHX_ r, s, a, of_type(STR),
                         with_type(aTHX_ r, some, UNDEF), FALSE);
        }
    to = lead(aTHX_ r, s, r->argv);
    EACH (r, to, i, a)
        if (a != WORLD && a != ABSENT) {
            lose_any(aTHX_ r, s, a);
            push_value(aTHX_ r, s, a, of_type(STR), FALSE);
        }
    may_die(aTHX_ r, s);
}

/* Each argument is in `is`, one for each op from `first` up to `last`. */
static items
run_c_sub(pTHX_ rhei *r, state *s, op_t *o, const c_sub *c, op_t *first,
          op_t *last, const items *is, items all)
{
    const int want = want_of(r, o);
    const char *kinds = c->takes;
    /* maxstr does nothing with a lone one */
    const bool compares = c->how == 'e' && *kinds == 's';
    const list_t *l;
    list_t *to, *gave = NULL;
    op_t *k;
    type_t gives = c->gives;
    entry one;
    U32 i, there = 0;
    int n;
    o->is_c = TRUE;
    may_die(aTHX_ r, s);
    if (compares)
        there = list_of(aTHX_ r, all)->always;
    /* `all` has made one list of them */
    for (k = first, n = 0; k != last; k = k->sibling, n++)
        if (is[n].last)
            is[n].last->next = NULL;
    if (*kinds)
        for (k = first, n = 0; k != last; k = k->sibling, n++) {
            const items args = is[n];
            if (k->type == OP_PUSHMARK || !*kinds)
                continue;
            l = read_list(aTHX_ r, s, args);
            if (*kinds == 'n' || *kinds == 's')
                takes(k, o,
                      of_list(aTHX_ r, s, l) | MAYBE_NONE(l)
                          | (compares && there < 2 ? DUAL : NONE),
                      *kinds == 'n' ? NOT_A_NUMBER : NOT_A_STRING,
                      *kinds == 'n' ? MAYBE_NUMBER : MAYBE_STRING);
            if (*kinds == 'n')
                all_converted(aTHX_ r, s, args);
            /* it is a string then, if it was not one */
            if (*kinds == 'w'
                || (*kinds == 'W'
                    && (k->sibling != last || l->n != 1 || l->more))) {
                const entry e = list_any(aTHX_ r, l);
                const list_t *cells = list_of(aTHX_ r, args);
                for (i = 0; i < cells->n; i++)
                    if (cells->at[i].cells)
                        write_cells(aTHX_ r, s,
                                    both(aTHX_ r, cells->at[i].cells,
                                         just(aTHX_ r, WORLD)),
                                    with_type(aTHX_ r, e.v, STR));
            }
            if (kinds[1] != '*')
                kinds++;
            if (!*kinds)
                break;
            /* so nobody knows which letter the next one has */
            if (l->n != 1 || l->more) {
                const char *t;
                for (t = kinds; *t; t++)
                    if (*t != *kinds && *t != '*') {
                        give_up(aTHX_ r, "a call of %s with a list", c->name);
                        return NOTHING;
                    }
            }
        }
    may_die(aTHX_ r, s);
    if (!strchr("fbrR", c->how))
        for (all = NOTHING, k = first, n = 0; k != last; k = k->sibling, n++)
            append(&all, is[n]);
    else { /* code comes first */
        value_t fits;
        set_t code;
        items over = NOTHING;
        atom by;
        sub_t *block;
        int n_seen;
        for (k = first, n = 0; k != last && k->type == OP_PUSHMARK;
             k = k->sibling, n++)
            NOOP;
        l = k != last ? list_of(aTHX_ r, is[n]) : NULL;
        if (!l || l->n != 1 || l->more) {
            give_up(aTHX_ r, "%s with code that is not known", c->name);
            return NOTHING;
        }
        code = led_to(aTHX_ r, scalar_of(aTHX_ r, s, is[n]), CODE, &fits);
        for (i = 1; i < r->sets[code].n; i++)
            if (r->atoms[r->sets[code].at[i]].b
                != r->atoms[r->sets[code].at[0]].b)
                break;
        if (!code || i < r->sets[code].n || has_atom(r, code, WORLD)
            || r->sub_at[r->atoms[r->sets[code].at[0]].b]->by_args) {
            give_up(aTHX_ r, "%s with code that is not known", c->name);
            return NOTHING;
        }
        by = r->sets[code].at[0];
        block = r->sub_at[r->atoms[by].b];
        /* if it never runs, there is nothing wrong in it */
        if (!SvCUR(block->name) || strEQ(SvPVX(block->name), "__ANON__"))
            block->was_read = TRUE;
        /* made before by a call that is still running: it has the variables of
         * both */
        for (n_seen = 0; r->sets[code].n > 1 && n_seen < block->nsees;
             n_seen++) {
            set_t seen = 0;
            for (i = 0; i < r->sets[code].n; i++)
                seen = both(aTHX_ r, seen,
                            name_now(r, s, atom_by(aTHX_ r, BY_PART, NAME,
                                                r->sets[code].at[i],
                                                block->sees[n_seen])));
            if (seen)
                put_name(
                    aTHX_ r, s,
                    atom_by(aTHX_ r, BY_PART, NAME, by, block->sees[n_seen]),
                    seen);
        }
        for (k = k->sibling, n++; k != last; k = k->sibling, n++)
            append(&over, is[n]);
        if (c->how == 'r' || c->how == 'R') {
            const value_t v =
                reduce_list(aTHX_ r, s, o, by, over, c->how == 'R');
            if (s->dead || r->gave_up)
                return NOTHING;
            return c->how == 'r' ? one_value(aTHX_ r, v)
                   : want == G_LIST
                       ? any_number(aTHX_ r, entry_of(v))
                       : one_value(aTHX_ r,
                                   with_type(aTHX_ r, v, INT | UNDEF));
        }
        to = list_of(aTHX_ r, over);
        if (!to->n && !to->more)
            return value(aTHX_ r, gives ? gives : UNDEF);
        lead(aTHX_ r, s, r->topic);
        give_cells(aTHX_ r, s, to, o);
        over = a_list(aTHX_ r, to);
        run_for_each(aTHX_ r, s, block->tree, by, &r->topic, 1, over, NO_ENTRY,
                     o, NULL, &gave);
        if (s->dead || r->gave_up)
            return NOTHING;
        if (gives)
            return value(aTHX_ r, gives);
        one = list_any(aTHX_ r, list_of(aTHX_ r, over));
        {
            const entry none = entry_of(of_type(UNDEF));
            return one_entry(aTHX_ r, join_entries(aTHX_ r, &one, &none));
        }
    }
    to = list_of(aTHX_ r, all);
    one = list_any(aTHX_ r, to);
    switch (c->how) {
    case 'G': {
        const atom new = at_op(aTHX_ r, o, GLOB_, 6);
        r->atoms[new].taken = TRUE;
        make(aTHX_ r, s, new);
        return one_value(aTHX_ r, ref_to(aTHX_ r, new));
    }
    case 'g':
        get_options(aTHX_ r, s, o, all);
        return value(aTHX_ r, gives);
    case '=':
        if (strstr(c->name, "catfile")
            && to->always < (strstr(c->name, "_fn_") ? 1 : 2))
            gives |= UNDEF;
        return want == G_LIST && gives == UNDEF
                   ? any_number(aTHX_ r, entry_of(of_type(UNDEF)))
                   : value(aTHX_ r, gives);
    case '+': {
        const type_t t = of_list(aTHX_ r, s, read_list(aTHX_ r, s, all));
        if (to->always)
            gives = NONE;
        if (to->n || to->more)
            gives |=
                t
                | (to->n == 1 && !to->more ? NONE : sum_of(OP_MULTIPLY, t, t))
                | (t & ~(type_t)(WHOLE | UNDEFS | INF_ | NAN_ | REFS)
                       ? INT | FLOAT
                       : INT);
        gives &= INT | FLOAT | (c->gives & UNDEF);
        /* a lone object comes back as it is */
        if (to->always < 2 && (to->n || to->more)) {
            const entry e = list_at(aTHX_ r, to, 0);
            const value_t v = read_entry(aTHX_ r, s, &e);
            if (look(r, s, v) & (OBJECT | WILD))
                return one_value(
                    aTHX_ r,
                    with_type(aTHX_ r, limit(aTHX_ r, v, REFS), gives));
        }
        return value(aTHX_ r, gives);
    }
    case 'd': {
        const value_t v = read_entry(aTHX_ r, s, &one);
        write_cells(aTHX_ r, s, just(aTHX_ r, WORLD),
                    with_type(aTHX_ r, v, STR));
        throw(aTHX_ r, v);
        may_die(aTHX_ r, s);
        s->dead = TRUE;
        return NOTHING;
    }
    case 'e':
        if (!to->always)
            gives |= UNDEF;
        if (gives) {
            const entry none = entry_of(of_type(gives));
            one = join_entries(aTHX_ r, &one, &none);
        }
        return one_entry(aTHX_ r, one);
    case 'i': { /* a number, and then the element */
        list_t *pairs = new_list(aTHX_ r);
        if (want != G_LIST)
            return value(aTHX_ r, INT);
        if (!to->n && !to->more)
            return NOTHING;
        pairs->more = TRUE;
        pairs->rest[0] = entry_of(of_type(INT));
        pairs->rest[1] = entry_of(read_entry(aTHX_ r, s, &one));
        return a_list(aTHX_ r, pairs);
    }
    case 'u':
        if (want != G_LIST)
            return value(aTHX_ r, INT);
        if (gives) {
            const entry none = entry_of(of_type(gives));
            one = join_entries(aTHX_ r, &one, &none);
        }
        break;
    case 'k':
    case 'v':
        one = half_of(aTHX_ r, to, c->how == 'v');
        one = entry_of(read_entry(aTHX_ r, s, &one));
        if (c->how == 'v')
            one.v = with_type(aTHX_ r, one.v, UNDEF);
        break;
    case 'p': {
        const atom pair = at_op(aTHX_ r, o, ARRAY, 6);
        SV *class = newSVpvs_flags("List::Util::_Pair", SVs_TEMP);
        const value_t key = (one = half_of(aTHX_ r, to, 0),
                             read_entry(aTHX_ r, s, &one)),
                      v = (one = half_of(aTHX_ r, to, 1),
                           read_entry(aTHX_ r, s, &one));
        leaf *with;
        if (!to->n && !to->more)
            return want == G_LIST ? NOTHING : value(aTHX_ r, UNDEF);
        r->atoms[pair].taken = now_many(r, pair);
        make(aTHX_ r, s, pair);
        push_value(aTHX_ r, s, pair, key, TRUE);
        push_value(aTHX_ r, s, pair, with_type(aTHX_ r, v, UNDEF), TRUE);
        look_at_class(aTHX_ r, s, class, 0, TRUE);
        with = new_leaf(aTHX_ r, s, pair);
        with->classes = just(aTHX_ r, atom_of_text(aTHX_ r, class));
        put(aTHX_ r, s, with);
        one = entry_of(ref_to(aTHX_ r, pair));
        break;
    }
    case 'o':
        if (GvSV(gv_fetchpvs("List::Util::RAND", GV_ADD, SVt_PV))
            && SvOK(GvSV(gv_fetchpvs("List::Util::RAND", GV_ADD, SVt_PV)))) {
            give_up(aTHX_ r, "$List::Util::RAND");
            return NOTHING;
        }
        if (want != G_LIST)
            break;
        if (!to->n && !to->more)
            return NOTHING;
        gave = new_list(aTHX_ r);
        *gave = *to;
        for (i = 0; i < to->n; i++)
            gave->at[i] = one;
        if (to->more)
            gave->rest[0] = gave->rest[1] = one;
        return a_list(aTHX_ r, gave);
    case '?':
        return want == G_LIST ? any_number(aTHX_ r, entry_of(of_type(gives)))
                              : value(aTHX_ r, gives);
    case 'l': { /* without the number that comes first */
        to = list_from(aTHX_ r, to, 1);
        one = list_any(aTHX_ r, to);
        break;
    }
    }
    if (want != G_LIST) {
        const entry none = entry_of(of_type(UNDEF));
        return one_entry(aTHX_ r, join_entries(aTHX_ r, &one, &none));
    }
    if (!one.cells && !one.v.type)
        return NOTHING;
    return any_number(aTHX_ r, one);
}

static items
method_call(pTHX_ rhei *r, state *s, op_t *o, op_t *first, op_t *last);
static const CV *sub_in(pTHX_ HV *stash, SV *name, bool *stub);
static void
set_autoload(pTHX_ rhei *r, state *s, HV *stash, SV *as, bool surely);
static bool written_in_c(pTHX_ rhei *r, state *s, op_t *o, const CV *cv,
                         items args, items *gave);

/* The arguments of the call o are held to what the sub asks of them, up to the
 * first that may be none or several. */
static void
hold(pTHX_ rhei *r, op_t *o, sub_t *sub, op_t *first, op_t *last,
     const items *is)
{
    op_t *k;
    U32 bit = 1, i, held = 0, given = 0;
    for (k = first; k != last && bit; k = k->sibling, is++) {
        if (k->type == OP_PUSHMARK)
            continue;
        if (!is->last || is->first != is->last || is->last->kind != ONE) {
            given = ~(U32)0;
            break;
        }
        held |= bit;
        bit <<= 1;
        given++;
    }
    for (i = 0; i < o->ncallees && o->callees[i] != sub; i++)
        NOOP;
    if (i == o->ncallees) {
        sub_t **all = TAKE(&r->memory, i + 1, sub_t *);
        if (i)
            Copy(o->callees, all, i, sub_t *);
        all[i] = sub;
        o->callees = all;
        o->ncallees++;
        o->held = o->ncallees == 1 ? held : o->held & held;
        o->given = o->ncallees == 1 || o->given == given ? given : ~(U32)0;
    }
    else {
        o->held &= held;
        if (o->given != given)
            o->given = ~(U32)0;
    }
}

static items
call(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *k = o->first, *what = NULL, *first, *last;
    sub_t *found;
    CV *cv;
    GV *gv;
    items *is, all = NOTHING, got = NOTHING;
    pin p;
    int i;
    if (k && k->type == OP_NULL && k->was == OP_LIST)
        k = k->first;
    for (last = k; last && last->sibling; last = last->sibling)
        NOOP;
    if (last && last->type == OP_NULL && last->was == OP_RV2CV && last->first
        && last->first->type == OP_GV)
        what = last->first;
    if (last && (last->type == OP_METHOD || last->method))
        return method_call(aTHX_ r, s, o, k, last);
    /* the fields of a parent class */
    if (last && last->type == OP_CONST && last->callee) {
        const sub_t *parent = find_sub(r, (CV *)last->callee);
        if (!parent) {
            give_up(aTHX_ r, "a parent class that cannot be read");
            return NOTHING;
        }
        for (; k != last && !s->dead && !r->gave_up; k = k->sibling) {
            if (is_holder(k))
                append(
                    &all,
                    one_value(aTHX_ r,
                              refs_to(aTHX_ r,
                                      holders(aTHX_ r, s, k).first->e.cells)));
            else if (k->type != OP_PUSHMARK)
                append(&all, one_value(aTHX_ r, scalar_of(aTHX_ r, s,
                                                          op(aTHX_ r, s, k))));
        }
        if (s->dead || r->gave_up)
            return NOTHING;
        return call_sub(aTHX_ r, s, code_of(aTHX_ r, parent), &all, o, G_VOID);
    }
    if (!what && last && last->type == OP_NULL && last->was == OP_RV2CV
        && last->first)
        return call_ref(aTHX_ r, s, o, k, last);
    if (!what || !what->callee) {
        give_up(aTHX_ r, "a call of what is not the name of a sub");
        return NOTHING;
    }
    cv = isGV_with_GP(what->callee) ? GvCV((GV *)what->callee)
                                    : (CV *)what->callee;
    gv = cv ? CvGV(cv) : (GV *)what->callee;

    if (changed_sub(aTHX_ r, s, what->callee))
        return call_ref(aTHX_ r, s, o, k, last);
    first = k;
    is = each_of(aTHX_ r, s, k, last);
    if (s->dead)
        return NOTHING;
    if (changed_sub(aTHX_ r, s, what->callee)) {
        give_up(aTHX_ r, "a call of %s, which its arguments give another body",
                GvNAME(gv));
        return NOTHING;
    }
    /* the call gets the variables, as they are now */
    for (k = first, i = 0; k != last; k = k->sibling, i++) {
        if (k->type != OP_PUSHMARK) {
            const type_t t = of_list(aTHX_ r, s, read_list(aTHX_ r, s, is[i]));
            k->has |= t;
            note_read(aTHX_ r, k, t);
            if (is[i].last && is[i].last->kind == ONE
                && (scalar_of(aTHX_ r, s, is[i]).type & (STR | CLEAN)) == STR)
                k->is_doubtful = TRUE;
        }
        append(&all, is[i]);
    }
    if (c_sub_of(aTHX_ cv, gv) && !o->asked) {
        if (!(o->flags & OPf_STACKED)
            && strchr("d=", c_sub_of(aTHX_ cv, gv)->how)
            && !strpbrk(c_sub_of(aTHX_ cv, gv)->takes,
                        "nswW")) /* &croak has those of its caller */
            is[0] = all = cells_at(
                aTHX_ r,
                cells_in(aTHX_ r, s, first_atom(r, lead(aTHX_ r, s, r->args))),
                0, 0);
        else if (!(o->flags & OPf_STACKED)) {
            give_up(aTHX_ r,
                    "a call of %s with the arguments of the sub around it",
                    c_sub_of(aTHX_ cv, gv)->name);
            return NOTHING;
        }
        HOLD(r, p, &all, 1);
        got = run_c_sub(aTHX_ r, s, o, c_sub_of(aTHX_ cv, gv), first, last, is,
                        all);
        LET_GO(r, p);
        return r->gave_up || s->dead ? NOTHING : got;
    }
    found = find_sub(r, cv);
    if (!found) {
        if (o->asked)
            return anything(aTHX_ r); /* it only marks a place */
        if (!cv || (!CvISXSUB(cv) && !CvROOT(cv))) {
            bool stub;
            const CV *other =
                sub_in(aTHX_ GvSTASH(gv), newSVpvs_flags("AUTOLOAD", SVs_TEMP),
                       &stub);
            found = find_sub(r, other);
            if (other)
                cv = (CV *)other;
            if (found)
                set_autoload(
                    aTHX_ r, s, GvSTASH(CvGV(other)),
                    sv_2mortal(Perl_newSVpvf(aTHX_ "%s::%s",
                                             HvNAME(GvSTASH(gv)), GvNAME(gv))),
                    FALSE);
        }
        else {
            HOLD(r, p, &all, 1);
            may_die(aTHX_ r, s);
            if (written_in_c(aTHX_ r, s, o, cv, all, &got)) {
                LET_GO(r, p);
                return r->gave_up || s->dead ? NOTHING : got;
            }
            LET_GO(r, p);
        }
    }
    may_die(aTHX_ r, s);
    if (!found && (!cv || (!CvISXSUB(cv) && !CvROOT(cv)))) {
        bool asks = r->asks_for
                    && hv_exists(r->asks_for, (const char *)&gv, sizeof(gv));
        const bool is_certain = !asks && has_subs(aTHX_ GvSTASH(gv));
        if (!asks && !is_certain) { /* it is said once for a package */
            const HV *of = GvSTASH(gv);
            SV **by;
            if (!r->not_here)
                r->not_here = (HV *)sv_2mortal((SV *)newHV());
            by = hv_fetch(r->not_here, (const char *)&of, sizeof(of), 1);
            if (!SvOK(*by))
                sv_setuv(*by, PTR2UV(o));
            asks = SvUV(*by) != PTR2UV(o);
        }
        o->found = o->found || asks;
        if (!asks)
            is_lost(aTHX_ r, o, is_certain,
                    Perl_newSVpvf(aTHX_ "Undefined subroutine &%s::%s called",
                                  HvNAME(GvSTASH(gv)), GvNAME(gv)));
        if (!is_certain) /* other code may give it one */
            return unseen(
                aTHX_ r, s,
                o->flags & OPf_STACKED
                    ? all
                    : cells_at(
                          aTHX_ r,
                          cells_in(aTHX_ r, s,
                                   first_atom(r, lead(aTHX_ r, s, r->args))),
                          0, 0),
                o, want_of(r, o));
        s->dead = TRUE;
        return NOTHING;
    }
    if (!found) {
        give_up(aTHX_ r, "a call of %s::%s, which is no sub of this program",
                HvNAME(GvSTASH(gv)), GvNAME(gv));
        return NOTHING;
    }
    o->found = TRUE;
    if (o->flags & OPf_STACKED)
        hold(aTHX_ r, o, found, first, last, is);
    all = call_sub(aTHX_ r, s, code_for(aTHX_ r, cv, found),
                   o->flags & OPf_STACKED ? &all : NULL, o, want_of(r, o));
    if (!s->dead)
        may_die(aTHX_ r, s);
    return all;
}

/* A call by a reference, or by a name that got another sub. Each argument that
 * is known gets an op of its own, as a rule asks one for each. */
static items
call_c(pTHX_ rhei *r, state *s, const op_t *by, const CV *cv,
       const items *args)
{
    op_t *const o = (op_t *)by, *first = NULL, **next = &first;
    const c_sub *c = c_sub_of(aTHX_ cv, NULL);
    const bool was_c = o->is_c;
    items all = args ? *args
                     : cells_at(
                           aTHX_ r,
                           cells_in(aTHX_ r, s,
                                    first_atom(r, lead(aTHX_ r, s, r->args))),
                           0, 0),
          got = NOTHING, *is;
    pin p;
    U32 i, n;
    /* perl compiled no $a and $b for it here */
    if (c && !o->more && strchr("rR", c->how))
        c = NULL;
    if (!args && (!c || !strchr("d=", c->how) || strpbrk(c->takes, "nswW")))
        c = NULL;
    HOLD(r, p, &all, 1);
    if (c) {
        const list_t *l = list_of(aTHX_ r, all);
        const bool apart = args && !l->more && l->always == l->n;
        n = apart ? l->n : 1;
        is = TAKE(&r->scratch, n + 1, items);
        for (i = 0; i < n; i++) {
            op_t *k = TAKE(&r->scratch, 1, op_t);
            k->type = OP_NULL;
            k->var = -1;
            k->line = o->line;
            k->file = o->file;
            is[i] = apart ? one_entry(aTHX_ r, l->at[i]) : all;
            *next = k;
            next = &k->sibling;
        }
        got = run_c_sub(aTHX_ r, s, o, c, first, NULL, is, all);
        o->is_c = was_c;
    }
    else {
        may_die(aTHX_ r, s);
        if (!args || !written_in_c(aTHX_ r, s, o, cv, all, &got))
            give_up(aTHX_ r,
                    "a call of %s::%s, which is no sub of this program",
                    HvNAME(GvSTASH(CvGV(cv))), GvNAME(CvGV(cv)));
    }
    LET_GO(r, p);
    return r->gave_up || s->dead ? NOTHING : got;
}

/* ---- objects. What is blessed has the names of its classes in its leaf:
 * ABSENT if it may have none, WORLD if any. */

#define MOST_KIN 64
/* lacks: one has no package */
typedef struct {
    HV *at[MOST_KIN];
    int n;
    bool sure, lacks;
} kin;
/* a class and those before it, as perl goes through them */
/* as: the name for $AUTOLOAD, or NULL. code: if the program put it there */
typedef struct {
    const CV *cv;
    SV *as;
    atom code;
    HV *in;
} way_in;
/* late: there is one, or it is made later. stub: the class where it is only
 * declared */
typedef struct {
    way_in *at;
    way_in few[64]; /* at is this, until there are more */
    int n, cap;
    bool misses, late;
    HV *stub;
} ways_in;
/* any: some class that is not known. plain: or no object */
typedef struct {
    set_t names;
    bool any, plain;
} blessing;

static blessing
blessings(pTHX_ rhei *r, const state *s, value_t v)
{
    blessing b;
    U32 i, k;
    atom a, c;
    b.names = 0;
    b.any = b.plain = cBOOL(v.type & (WILD | KNOWN));
    EACH (r, v.set, i, a)
        if (r->atoms[a].kind != TEXT) {
            const leaf *l = leaf_at(r, s, a);
            const set_t classes =
                l && l->classes ? l->classes : just(aTHX_ r, ABSENT);
            EACH (r, classes, k, c) {
                if (c == ABSENT)
                    b.plain = TRUE;
                else if (c == WORLD || c == r->some_class)
                    b.any = TRUE;
                else
                    b.names = both(aTHX_ r, b.names, just(aTHX_ r, c));
            }
        }
    return b;
}

static int
isa_var(pTHX_ const rhei *r, HV *stash)
{
    SV **gv = hv_fetchs(stash, "ISA", 0);
    int i;
    if (gv && isGV_with_GP(*gv))
        for (i = 0; i < r->nvars; i++)
            if (r->vars[i].gv == (GV *)*gv && r->vars[i].reached
                && r->vars[i].name[0] == '@')
                return i;
    return -1;
}

static void
add_kin(pTHX_ rhei *r, state *s, SV *name, kin *k)
{
    HV *stash = gv_stashsv(name, 0);
    AV *all;
    list_t *l;
    U32 i;
    int j, var;
    if (!stash)
        k->lacks = TRUE;
    if (!stash || r->gave_up)
        return;
    for (j = 0; j < k->n; j++)
        if (k->at[j] == stash)
            return;
    if (k->n == MOST_KIN) {
        give_up(aTHX_ r, "a class with too many parents");
        return;
    }
    var = isa_var(aTHX_ r, stash);
    if (var < 0) {
        all = mro_get_linear_isa(stash);
        for (i = 0; i < av_count(all); i++) {
            HV *one = gv_stashsv(AvARRAY(all)[i], 0);
            if (one && isa_var(aTHX_ r, one) >= 0)
                break;
        }
        /* perl knows them all, in their order */
        if (!k->n && i == av_count(all)) {
            for (i = 0; i < av_count(all) && k->n < MOST_KIN; i++) {
                HV *one = gv_stashsv(AvARRAY(all)[i], 0);
                if (one)
                    k->at[k->n++] = one;
                else
                    k->lacks = TRUE;
            }
            return;
        }
        k->at[k->n++] = stash;
        {
            SV **gv = hv_fetchs(stash, "ISA", 0);
            all = gv && isGV_with_GP(*gv) ? GvAV((GV *)*gv) : NULL;
            for (i = 0; all && i < av_count(all); i++)
                if (AvARRAY(all)[i])
                    add_kin(aTHX_ r, s, AvARRAY(all)[i], k);
        }
        return;
    }
    if (HvMROMETA(stash)->mro_which->length == 2) {
        give_up(aTHX_ r, "%s, which changes, with the order of c3",
                r->vars[var].name);
        return;
    }
    k->at[k->n++] = stash;
    l = read_list(aTHX_ r, s, elements_of(aTHX_ r, s, lead(aTHX_ r, s, var)));
    for (i = 0; i < l->n + 2 && !r->gave_up; i++) {
        const value_t v = i < l->n ? l->at[i].v : l->rest[i - l->n].v;
        set_t texts;
        U32 n;
        atom t;
        if (!v.type)
            continue;
        if (!known_texts(aTHX_ r, v, &texts) && r->apart) {
            k->sure = FALSE;
            return;
        }
        if (!known_texts(aTHX_ r, v, &texts)) {
            give_up(aTHX_ r, "%s, of which it is not known what is in it",
                    r->vars[var].name);
            return;
        }
        if (i >= l->always || r->sets[texts].n != 1)
            k->sure = FALSE;
        EACH (r, texts, n, t)
            add_kin(aTHX_ r, s, r->atoms[t].text, k);
    }
}

static kin
kin_of(pTHX_ rhei *r, state *s, SV *name)
{
    kin k;
    k.n = 0;
    k.sure = TRUE;
    k.lacks = FALSE;
    add_kin(aTHX_ r, s, name, &k);
    return k;
}

static void
no_ways(ways_in *w)
{
    w->at = w->few;
    w->cap = C_ARRAY_LENGTH(w->few);
    w->n = 0;
    w->stub = NULL;
    w->misses = w->late = FALSE;
}

static void
add_way(pTHX_ rhei *r, ways_in *w, const CV *cv, SV *as, atom code)
{
    int i;
    for (i = 0; i < w->n; i++)
        if (w->at[i].cv == cv && w->at[i].code == code
            && (w->at[i].as == as
                || (as && w->at[i].as && sv_eq(as, w->at[i].as))))
            return;
    if (w->n == w->cap) {
        way_in *more = TAKE(&r->memory, w->cap * 2, way_in);
        Copy(w->at, more, w->n, way_in);
        w->at = more;
        w->cap *= 2;
    }
    w->at[w->n].cv = cv;
    w->at[w->n].code = code;
    w->at[w->n].in = NULL;
    w->at[w->n++].as = as;
}

/* The sub of that name in a package. stub: it is only declared there. */
static const CV *
sub_in(pTHX_ HV *stash, SV *name, bool *stub)
{
    HE *he = stash ? hv_fetch_ent(stash, name, 0, 0) : NULL;
    SV *at = he ? HeVAL(he) : NULL;
    /* a constant: perl makes a sub of it when it is asked for */
    if (at && SvROK(at) && SvTYPE(SvRV(at)) != SVt_PVCV) {
        gv_fetchsv(sv_2mortal(Perl_newSVpvf(aTHX_ "%" HEKf "::%" SVf,
                                            HEKfARG(HvNAME_HEK(stash)),
                                            SVfARG(name))),
                   0, SVt_PVCV);
        at = HeVAL(he);
    }
    const CV *cv = !at ? NULL
                   : isGV_with_GP(at)
                       ? (GvCVGEN((GV *)at) ? NULL : GvCV((GV *)at))
                   : SvROK(at) && SvTYPE(SvRV(at)) == SVt_PVCV ? (CV *)SvRV(at)
                                                               : NULL;
    if (!cv) {
        *stub = at && (SvPOK(at) || SvIOK(at)) && !isGV(at);
        return NULL;
    }
    *stub = !CvISXSUB(cv) && !CvROOT(cv);
    return *stub ? NULL : cv;
}

/* The subs that the program gave that name in the package, if it did. *stays:
 * or the search goes on. */
static bool
add_changed(pTHX_ rhei *r, const state *s, HV *stash, SV *name, ways_in *w,
            bool *stays)
{
    HE *he = stash ? hv_fetch_ent(stash, name, 0, 0) : NULL;
    const set_t now =
        he && isGV_with_GP(HeVAL(he)) ? changed_sub(aTHX_ r, s, HeVAL(he)) : 0;
    U32 i;
    atom a;
    *stays = FALSE;
    EACH (r, now, i, a) {
        if (a == WORLD)
            give_up(aTHX_ r, "a method that is not known, %s",
                    SvPV_nolen(name));
        else if (a == ABSENT)
            *stays = TRUE;
        else
            add_way(aTHX_ r, w, r->sub_at[r->atoms[a].b]->cv, NULL, a);
    }
    return now != 0;
}

/* The subs that a method of a class may be. */
static bool is_loaded_now(pTHX_ rhei *r, const state *s, const file *f);

static void
find_method(pTHX_ rhei *r, state *s, SV *class, SV *name, bool is_super,
            bool may_autoload, ways_in *w)
{
    kin k = kin_of(aTHX_ r, s, class);
    bool stub = FALSE, late = FALSE, sure;
    const sub_t *sub;
    int i, turn;
    if (r->gave_up)
        return;
    /* main::P is P */
    if (gv_stashsv(class, 0))
        class = sv_2mortal(newSVhek(HvNAME_HEK(gv_stashsv(class, 0))));
    if (k.n < MOST_KIN && gv_stashpvs("UNIVERSAL", 0))
        k.at[k.n++] = gv_stashpvs("UNIVERSAL", 0);
    for (turn = 0; turn < (may_autoload ? 2 : 1); turn++) {
        SV *what = turn ? newSVpvs_flags("AUTOLOAD", SVs_TEMP) : name;
        for (i = is_super ? 1 : 0; i < k.n; i++) {
            bool stays;
            if (add_changed(aTHX_ r, s, k.at[i], what, w, &stays)) {
                if (k.sure && !stays)
                    return;
                /* one that a loop makes, say: it is hard to know that it did
                 */
                if (k.sure && w->n)
                    late = TRUE;
                continue;
            }
            const CV *cv = sub_in(aTHX_ k.at[i], what, &stub);
            if (stub)
                w->stub = k.at[i];
            if (stub && k.sure)
                break;
            if (!cv)
                continue;
            sub = find_sub(r, cv);
            /* or a file still has to make it */
            sure = k.sure
                   && !(sub && sub->from
                        && !is_loaded_now(aTHX_ r, s, sub->from));
            add_way(aTHX_ r, w, cv,
                    turn ? sv_2mortal(Perl_newSVpvf(
                               aTHX_ "%" SVf "::%s%" SVf, SVfARG(class),
                               is_super ? "SUPER::" : "", SVfARG(name)))
                         : NULL,
                    0);
            if (sure)
                return;
            if (!k.sure)
                continue;
            late = TRUE;
        }
    }
    if (late)
        w->late = TRUE;
    else
        w->misses = TRUE; /* or it may: which parents there are is not sure */
}

/* All subs of a name, whatever their package. */
static void
add_named(pTHX_ rhei *r, const state *s, HV *stash, SV *name, ways_in *w,
          int depth)
{
    HE **all;
    STRLEN i;
    bool stub, stays;
    if (!add_changed(aTHX_ r, s, stash, name, w, &stays)) {
        const CV *cv = sub_in(aTHX_ stash, name, &stub);
        if (cv) {
            int n;
            add_way(aTHX_ r, w, cv, NULL, 0);
            /* (main: more than one) */
            for (n = 0; n < w->n; n++)
                if (w->at[n].cv == cv && !w->at[n].code)
                    w->at[n].in = w->at[n].in && w->at[n].in != stash
                                      ? PL_defstash
                                      : stash;
        }
    }
    if (depth > 20 || !HvARRAY(stash))
        return;
    all = HvARRAY(stash);
    for (i = 0; i <= HvMAX(stash); i++) {
        const HE *he;
        for (he = all[i]; he; he = HeNEXT(he)) {
            const STRLEN len = HeKLEN(he);
            HV *in;
            if (len < 2 || strNE(HeKEY(he) + len - 2, "::")
                || !isGV_with_GP(HeVAL(he)))
                continue;
            in = GvHV((GV *)HeVAL(he));
            if (in && in != stash && in != PL_defstash)
                add_named(aTHX_ r, s, in, name, w, depth + 1);
        }
    }
}

/* 1: a class is one of another. 2: it is not. 3: maybe. */
static int
derives(pTHX_ rhei *r, state *s, SV *class, SV *from)
{
    const kin k = kin_of(aTHX_ r, s, class);
    HV *stash = gv_stashsv(from, 0);
    int i;
    if (sv_eq(class, from) || text_is(aTHX_ from, "UNIVERSAL"))
        return 1;
    for (i = 0; stash && i < k.n; i++)
        if (k.at[i] == stash)
            return k.sure ? 1 : 3;
    return k.lacks && !stash ? 3 : 2;
}

/* What a test of the class says of a reference, as with derives. */
static int
says_of(pTHX_ rhei *r, state *s, atom a, int how, SV *text)
{
    static const char *const KINDS[] = {NULL,   NULL,     "ARRAY",
                                        "HASH", "OBJECT", "CODE"};
    const leaf *l = leaf_at(r, s, a);
    const set_t classes = l && l->classes ? l->classes : just(aTHX_ r, ABSENT);
    const int kind = r->atoms[a].kind;
    int says = 0, is_kind = 0;
    U32 i;
    atom c;
    if (how == IS_NAMED || how == IS_KIND || how == IS_A) {
        if (kind >= ARRAY && kind <= CODE)
            is_kind = text_is(aTHX_ text, KINDS[kind]) ? 1 : 2;
        else if (is_qr(r, a))
            is_kind = text_is(aTHX_ text, "REGEXP") ? 1 : 2;
        else
            is_kind = text_is(aTHX_ text, "ARRAY")
                              || text_is(aTHX_ text, "HASH")
                              || text_is(aTHX_ text, "CODE")
                          ? 2
                          : 3;
    }
    if (how == IS_KIND)
        return is_kind;
    EACH (r, classes, i, c) {
        if (c == WORLD || c == r->some_class)
            says |= how == IS_OBJECT ? 1 : 3;
        else if (c == ABSENT)
            says |= how == IS_REF ? 1 : how == IS_NAMED ? is_kind : 2;
        else if (how == IS_OBJECT)
            says |= 1;
        else if (how == IS_A)
            says |= is_kind == 1
                        ? 1
                        : (is_kind & 1)
                              | derives(aTHX_ r, s, r->atoms[c].text, text);
        else if (how == CAN) {
            ways_in w;
            no_ways(&w);
            find_method(aTHX_ r, s, r->atoms[c].text, text, FALSE, FALSE, &w);
            says |= (w.n || w.stub ? 1 : 0) | (w.misses || w.late ? 2 : 0);
        }
        else if (how == IS_NAMED)
            says |= sv_eq(r->atoms[c].text, text) ? 1 : 2;
        else
            says |= text_is(aTHX_ r->atoms[c].text, "0") ? 2 : 1;
    }
    return says;
}

static void
split_refs(pTHX_ rhei *r, state *s, value_t v, int how, SV *text, value_t *yes,
           value_t *no)
{
    pile is, is_not;
    U32 i;
    atom a;
    const value_t others = limit(aTHX_ r, v, ~(type_t)REFS);
    const type_t open = v.type & (WILD | KNOWN);
    pile_start(&is);
    pile_start(&is_not);
    EACH (r, v.set, i, a)
        if (r->atoms[a].kind != TEXT) {
            const int says = says_of(aTHX_ r, s, a, how, text);
            if (says & 1)
                pile_on(aTHX_ &is, &a, 1);
            if (says & 2)
                pile_on(aTHX_ &is_not, &a, 1);
        }
    *yes = refs_to(aTHX_ r, pile_done(aTHX_ r, &is));
    *no = refs_to(aTHX_ r, pile_done(aTHX_ r, &is_not));
    yes->type |= open;
    no->type |= open;
    if ((how == IS_NAMED || how == IS_KIND) && !SvCUR(text))
        *yes = join(aTHX_ r, *yes, others);
    else
        *no = join(aTHX_ r, *no, others);
}

/* The names that ref gives, or those of the classes alone. */
static value_t
class_names(pTHX_ rhei *r, const state *s, value_t v)
{
    const blessing b = blessings(aTHX_ r, s, v);
    value_t names = NOTHING_YET;
    U32 i;
    atom c;
    EACH (r, b.names, i, c)
        names = join(aTHX_ r, names, of_text(aTHX_ r, r->atoms[c].text));
    return b.any ? with_type(aTHX_ r, names, STR) : names;
}

/* perl may call it for one of these things. */
static void
destroys(pTHX_ rhei *r, const CV *cv, set_t things, bool any, SV *as,
         SV *class)
{
    sub_t *sub = sub_of(aTHX_ r, cv);
    call_by_perl *c;
    set_t all;
    if (!sub || CvISXSUB(cv) || (!sub->cannot && does_nothing(sub->tree)))
        return;
    if (!find_sub(r, cv)) {
        give_up(aTHX_ r, "an object of %s, whose %s was not found before",
                class ? SvPV_nolen(class) : "any class",
                as ? "AUTOLOAD" : "DESTROY");
        return;
    }
    for (c = r->calls;
         c && !(c->sub == sub && (as ? c->as && sv_eq(as, c->as) : !c->as));
         c = c->next)
        NOOP;
    if (!c) {
        c = TAKE(&r->memory, 1, call_by_perl);
        c->sub = sub;
        c->as = as ? keep_text(aTHX_ r, newSVsv(as)) : NULL;
        c->next = r->calls;
        r->calls = c;
        r->late_grew = news(r);
    }
    all = both(aTHX_ r, c->things, things);
    if (all == c->things && (c->any || !any))
        return;
    c->things = all;
    c->any = c->any || any;
    r->late_grew = news(r);
}

/* An object that is gone may run a sub at any time. So may an operator, if the
 * class says so. things: the objects. any: or others. */
static void
look_at_class(pTHX_ rhei *r, state *s, SV *name, set_t things, bool any)
{
    ways_in w;
    HV *stash = name ? gv_stashsv(name, 0) : NULL;
    int i;
    /* may_be_any: its parents too may be other ones later */
    bool changes = !name, may_be_any = !stash;
    AV *kin = stash ? mro_get_linear_isa(stash) : NULL;
    value_t v = NOTHING_YET;
    v.set = things;
    tell_deed(aTHX_ r, GETS_CLASS, NULL, v, name, 0, any);
    no_ways(&w);
    if (stash && Gv_AMG(stash)) {
        give_up(aTHX_ r, "an object of %s, which overloads operators",
                SvPV_nolen(name));
        return;
    }
    for (i = 0; i < r->nvars; i++)
        if (r->vars[i].gv && r->vars[i].reached && r->vars[i].name[0] == '@'
            && strEQ(GvNAME(r->vars[i].gv), "ISA")) {
            SSize_t k;
            changes = TRUE;
            for (k = 0; kin && k <= av_top_index(kin); k++)
                if (gv_stashsv(*av_fetch(kin, k, 0), 0)
                    == GvSTASH(r->vars[i].gv))
                    may_be_any = TRUE;
        }
    if (changes) {
        ways_in all;
        bool stub;
        no_ways(&all);
        add_named(aTHX_ r, s, PL_defstash,
                  newSVpvs_flags("AUTOLOAD", SVs_TEMP), &all, 0);
        for (i = 0; i < all.n; i++)
            if (find_sub(r, all.at[i].cv)
                && !sub_in(aTHX_ CvSTASH(all.at[i].cv),
                           newSVpvs_flags("DESTROY", SVs_TEMP), &stub))
                destroys(aTHX_ r, all.at[i].cv, things, any,
                         sv_2mortal(newSVpvs("")), name);
        all.n = 0;
        if (may_be_any)
            add_named(aTHX_ r, s, PL_defstash,
                      newSVpvs_flags("DESTROY", SVs_TEMP), &all, 0);
        for (i = 0; i < all.n; i++)
            if (find_sub(r, all.at[i].cv))
                destroys(aTHX_ r, all.at[i].cv, things, any, NULL, name);
        if (may_be_any)
            return;
    }
    find_method(aTHX_ r, s, name, newSVpvs_flags("DESTROY", SVs_TEMP), FALSE,
                TRUE, &w);
    for (i = 0; i < w.n; i++)
        destroys(aTHX_ r, w.at[i].cv, things, any, w.at[i].as, name);
}

/* Each of these things is an object of one of the classes from now on. */
static void
bless_all(pTHX_ rhei *r, state *s, set_t things, set_t classes)
{
    U32 i, k;
    atom a, c;
    EACH (r, classes, i, c)
        look_at_class(aTHX_ r, s,
                      c == WORLD || c == r->some_class ? NULL
                                                       : r->atoms[c].text,
                      texts_only(aTHX_ r, things, FALSE),
                      !things || has_atom(r, things, WORLD));
    if (r->gave_up)
        return;
    EACH (r, things, i, a)
        if (r->atoms[a].kind != TEXT && a != WORLD && a != ABSENT) {
            const leaf *old = leaf_at(r, s, a);
            leaf *l;
            if (!old) { /* a named sub has none */
                make(aTHX_ r, s, a);
                old = leaf_at(r, s, a);
            }
            l = new_leaf(aTHX_ r, s, a);
            k = r->sets[things].n;
            l->classes =
                k == 1 && !r->atoms[a].many
                    ? classes
                    : both(aTHX_ r, classes,
                           old && old->classes ? old->classes
                                               : just(aTHX_ r, ABSENT));
            put(aTHX_ r, s, l);
        }
}

/* The name that perl gives a class: without main:: before it. */
static SV *
class_name(pTHX_ SV *name)
{
    HV *stash = gv_stashsv(name, 0);
    const char *at = SvPV_nolen(name);
    if (stash && HvNAME(stash))
        return sv_2mortal(newSVhek(HvNAME_HEK(stash)));
    while (strnEQ(at, "main::", 6) || strnEQ(at, "::", 2))
        at += *at == 'm' ? 6 : 2;
    return at == SvPV_nolen(name)
               ? name
               : newSVpvn_flags(at, SvEND(name) - at, SVs_TEMP | SvUTF8(name));
}

static items
bless_rule(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *k = o->first, *of;
    items *is;
    value_t v, class;
    set_t classes, refs;
    if (k && (k->type == OP_NULL || k->type == OP_PUSHMARK) && !k->first)
        k = k->sibling;
    if (!k) {
        no_rule(aTHX_ r, o);
        return NOTHING;
    }
    of = k;
    is = each_of(aTHX_ r, s, k, NULL);
    if (s->dead)
        return NOTHING;
    if (of->sibling) {
        class = scalar_of(aTHX_ r, s, is[1]);
        takes(of->sibling, o, look(r, s, class), WILD | KNOWN | UNDEFS, 0);
        class = limit(aTHX_ r, class, ~(type_t)REFS);
        if (!class.type) {
            may_die(aTHX_ r, s);
            s->dead = TRUE;
            return NOTHING;
        }
        if (!known_texts(aTHX_ r, class, &classes))
            classes = both(aTHX_ r, texts_only(aTHX_ r, class.set, TRUE),
                           just(aTHX_ r, WORLD));
        {
            const atom none = atom_of_text(aTHX_ r, sv_2mortal(newSVpvs("")));
            set_t named = 0;
            U32 i;
            atom c;
            EACH (r, classes, i, c)
                named =
                    both(aTHX_ r, named,
                         just(aTHX_ r,
                              c == WORLD || c == none
                                  ? c
                                  : atom_of_text(
                                        aTHX_ r,
                                        class_name(aTHX_ r->atoms[c].text))));
            classes = named;
            if (has_atom(r, classes, none))
                classes = both(
                    aTHX_ r, without(aTHX_ r, classes, none),
                    just(aTHX_ r,
                         atom_of_text(aTHX_ r, sv_2mortal(newSVpvs("main")))));
        }
    }
    else
        classes = just(
            aTHX_ r,
            atom_of_text(aTHX_ r, sv_2mortal(newSVhek(HvNAME_HEK(o->stash)))));
    v = scalar_of(aTHX_ r, s, is[0]);
    takes(of, o, look(r, s, v), UNDEFS | TEXTS, 0);
    may_die(aTHX_ r, s);
    v = limit(aTHX_ r, v, REFS);
    if (!v.type) {
        s->dead = TRUE;
        return NOTHING;
    }
    refs = texts_only(aTHX_ r, v.set, FALSE);
    bless_all(aTHX_ r, s, refs, classes);
    if (v.type & WILD)
        bless_all(aTHX_ r, s, 0, classes);
    return r->gave_up ? NOTHING : one_value(aTHX_ r, v);
}

/* ---- classes with fields. An object has a cell or a container for each, by
 * the number of the field. */

static atom
field_name(pTHX_ rhei *r, int n)
{
    return atom_of_text(aTHX_ r, sv_2mortal(newSViv(n)));
}

/* The objects among these that a method of this package takes. */
static set_t
instances(pTHX_ rhei *r, state *s, value_t v, HV *stash)
{
    SV *class = sv_2mortal(newSVhek(HvNAME_HEK(stash)));
    set_t to = 0;
    U32 i;
    atom a;
    EACH (r, v.set, i, a)
        if (r->atoms[a].kind == FIELDS
            && says_of(aTHX_ r, s, a, IS_A, class) & 1)
            to = both(aTHX_ r, to, just(aTHX_ r, a));
    if (v.type & WILD) {
        if (r->telling) { /* one made later is one of them */
            if (r->telling->objects && r->telling->objects != r->nobjects)
                r->telling->fails = TRUE;
            r->telling->objects = r->nobjects;
        }
        for (a = 0; a < r->natoms; a++)
            if (r->atoms[a].kind == FIELDS && leaf_at(r, s, a)
                && says_of(aTHX_ r, s, a, IS_A, class) & 1)
                to = both(aTHX_ r, to, just(aTHX_ r, a));
    }
    return to;
}

static items
method_starts(pTHX_ rhei *r, state *s, op_t *o)
{
    HV *stash = r->here->stash;
    value_t v;
    set_t self, params = 0;
    int i;
    items left = NOTHING;
    pin p;
    if (o->private & OPpSELF_IN_PAD)
        v = contents(aTHX_ r, s, lead(aTHX_ r, s, o->var));
    else {
        const set_t arrays = lead(aTHX_ r, s, r->args);
        list_t *l = list_of(aTHX_ r, elements_of(aTHX_ r, s, arrays));
        U32 k;
        atom a;
        v = !l->n && !l->more
                ? of_type(UNDEF)
                : read_entry(aTHX_ r, s, l->n ? &l->at[0] : &l->rest[0]);
        if (o->private & OPpINITFIELDS && l->n > 1)
            params = texts_only(aTHX_ r, read_entry(aTHX_ r, s, &l->at[1]).set,
                                FALSE);
        /* perl leaves its arguments on the stack */
        if (o->is_list && r->want == G_LIST)
            left = a_list(aTHX_ r, l);
        l = list_from(aTHX_ r, l, 1);
        EACH (r, arrays, k, a)
            if (a != WORLD && a != ABSENT)
                put_shape(aTHX_ r, s, a, shape_of(aTHX_ r, l));
        HOLD(r, p, &left, 1);
        open_my(aTHX_ r, s, o, o->var);
        LET_GO(r, p);
    }
    self = instances(aTHX_ r, s, v, stash);
    if (r->gave_up)
        return NOTHING;
    if (!self) {
        U32 k, j;
        atom a, c;
        bool other = v.type & ~(type_t)REF_ || !v.set;
        /* an object of another class, for which perl has other words */
        if (r->caller)
            EACH (r, v.set, k, a) {
                const leaf *l =
                    r->atoms[a].kind == FIELDS ? leaf_at(r, s, a) : NULL;
                if (!l || !l->classes)
                    other = TRUE;
                else
                    EACH (r, l->classes, j, c)
                        if (c == WORLD || c == ABSENT || c == r->some_class)
                            other = TRUE;
                        else
                            complain_of_call(
                                aTHX_ r,
                                sv_2mortal(Perl_newSVpvf(
                                    aTHX_ "Cannot invoke a method of \"%s\" "
                                          "on an instance of \"%" SVf "\"",
                                    HvNAME(stash), SVfARG(r->atoms[c].text))),
                                FALSE);
            }
        wrong_call(aTHX_ r, s,
                   !other ? NULL
                          : sv_2mortal(Perl_newSVpvf(
                                aTHX_ "Cannot invoke method \"%" SVf
                                      "\" on a non-instance",
                                SVfARG(r->here->name))));
        /* after a signature, perl names the line of the method */
        call_has_line(aTHX_ r, o->cop_line);
        return NOTHING;
    }
    call_is_fine(aTHX_ r);
    may_die(aTHX_ r, s);
    write_cells(aTHX_ r, s, lead(aTHX_ r, s, o->var), refs_to(aTHX_ r, self));
    for (i = 0; i < o->nmore; i += 2) {
        const var_t *var = &r->vars[o->more[i]];
        const atom name = field_name(aTHX_ r, o->more[i + 1]);
        set_t cells = 0;
        U32 k;
        atom a;
        EACH (r, self, k, a)
            cells = both(aTHX_ r, cells, cells_of_part(aTHX_ r, s, a, name));
        /* it has no value yet: a new one */
        if (has_atom(r, cells, ABSENT)) {
            r->atoms[var->own].taken = TRUE;
            cells = both(aTHX_ r, without(aTHX_ r, cells, ABSENT),
                         just(aTHX_ r, make(aTHX_ r, s, var->own)));
        }
        keep_name(aTHX_ r, s, var->key);
        put_name(aTHX_ r, s, var->key, cells);
    }
    if (o->private & OPpINITFIELDS && o->count) {
        const atom name = r->vars[o->count - 1].key;
        keep_name(aTHX_ r, s, name);
        put_name(aTHX_ r, s, name, params);
    }
    return left;
}

static void
field_starts(pTHX_ rhei *r, state *s, op_t *o)
{
    const int kind = o->private & OPpINITFIELD_AV   ? ARRAY
                     : o->private & OPpINITFIELD_HV ? HASH
                                                    : CELL;
    const atom name = field_name(aTHX_ r, (int)o->count);
    set_t self, cells = 0;
    items is = o->first ? all_of(aTHX_ r, s, o->first) : NOTHING;
    pin p;
    U32 i;
    atom a;
    if (s->dead || r->gave_up)
        return;
    HOLD(r, p, &is, 1);
    is = kind == CELL ? one_value(aTHX_ r, o->first ? scalar_of(aTHX_ r, s, is)
                                                    : of_type(UNDEF))
                      : settle(aTHX_ r, s, is);
    self = contents(aTHX_ r, s, name_now(r, s, r->vars[o->more[0]].key)).set;
    EACH (r, self, i, a)
        if (r->atoms[a].kind == FIELDS) {
            const atom cell = atom_by(aTHX_ r, BY_PART, kind, a, name);
            r->atoms[cell].taken = TRUE;
            make(aTHX_ r, s, cell);
            cells = both(aTHX_ r, cells, just(aTHX_ r, cell));
            put_part(aTHX_ r, s, a, name,
                     r->sets[self].n == 1 && !r->atoms[a].many
                         ? just(aTHX_ r, cell)
                         : both(aTHX_ r, cells_of_part(aTHX_ r, s, a, name),
                                just(aTHX_ r, cell)));
        }
    if (kind == CELL)
        write_cells(aTHX_ r, s, cells, is.first->e.v);
    else if (kind == ARRAY)
        push_list(aTHX_ r, s, cells, list_of(aTHX_ r, is));
    else
        put_pairs(aTHX_ r, s, cells, &is);
    LET_GO(r, p);
    if (o->var >= 0) {
        keep_name(aTHX_ r, s, r->vars[o->var].key);
        put_name(aTHX_ r, s, r->vars[o->var].key, cells);
    }
}

/* A parameter that is given is taken out. If not, there is the default. */
static items
param_or(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *k = o->first, *hash = k ? k->first : NULL;
    items in, got = NOTHING, other;
    set_t texts, cells;
    state *no;
    if (!hash || !hash->sibling || !is_hash(hash)
        || !(o->private & OPpHELEMEXISTSOR_DELETE)
        || !known_texts(aTHX_ r, hash->sibling->constant, &texts)
        || r->sets[texts].n != 1) {
        no_rule(aTHX_ r, o);
        return NOTHING;
    }
    in = holders(aTHX_ r, s, hash);
    if (s->dead || r->gave_up)
        return NOTHING;
    cells = 0;
    {
        const atom name = r->sets[texts].at[0];
        const set_t hashes = in.first->e.cells;
        U32 i;
        atom h;
        EACH (r, hashes, i, h)
            cells = both(aTHX_ r, cells, cells_of_part(aTHX_ r, s, h, name));
        no = copy_state(aTHX_ r, s);
        if (without(aTHX_ r, cells, ABSENT)) {
            got =
                one_value(aTHX_ r, contents(aTHX_ r, s,
                                            without(aTHX_ r, cells, ABSENT)));
            EACH (r, hashes, i, h)
                if (h != WORLD && h != ABSENT)
                    put_part(aTHX_ r, s, h, name,
                             r->sets[hashes].n == 1 && !r->atoms[h].many
                                 ? just(aTHX_ r, ABSENT)
                                 : maybe_not(aTHX_ r, cells_of_part(aTHX_ r, s,
                                                                    h, name)));
        }
        else
            s->dead = TRUE;
    }
    if (!has_atom(r, cells, ABSENT) && !has_atom(r, cells, WORLD))
        return got;
    if (k->sibling && k->sibling->type == OP_DIE && k->sibling->first
        && !without(aTHX_ r, cells, ABSENT)) {
        const op_t *what = k->sibling->first;
        set_t text;
        if (what->type == OP_PUSHMARK)
            what = what->sibling;
        if (what && known_texts(aTHX_ r, what->constant, &text)
            && r->sets[text].n == 1) {
            wrong_call(
                aTHX_ r, no,
                newSVsv_flags(r->atoms[r->sets[text].at[0]].text, SVs_TEMP));
            s->dead = TRUE;
            return NOTHING;
        }
    }
    other = k->sibling ? op(aTHX_ r, no, k->sibling)
                       : one_value(aTHX_ r, of_type(UNDEF));
    return ways_meet(aTHX_ r, s, no, got, other);
}

/* Class->new, for a class with fields. */
static items
construct(pTHX_ rhei *r, state *s, op_t *o, HV *stash, items args)
{
    struct xpvhv_aux *aux = HvAUX(stash);
    SV *name = sv_2mortal(newSVhek(HvNAME_HEK(stash)));
    const sub_t *sub = find_sub(r, aux->xhv_class_initfields_cv);
    list_t *l = list_of(aTHX_ r, args);
    atom object, params;
    items given[2], self;
    pin p, q;
    AV *adjust = aux->xhv_class_adjust_blocks;
    U32 i;
    /* (the calls in it go well before all is) */
    const bool fine = o->fine;
    if (!sub) {
        give_up(aTHX_ r, "an object of %s, which cannot be read",
                SvPV_nolen(name));
        return NOTHING;
    }
    l = list_from(aTHX_ r, l, 1);
    if (l->parity == 2 && l->always)
        complain(aTHX_ r, o,
                 sv_2mortal(Perl_newSVpvf(
                     aTHX_ "Odd number of arguments passed to \"%" SVf
                           "\" constructor",
                     SVfARG(name))));
    given[0] = a_list(aTHX_ r, l);
    HOLD(r, p, given, 1);
    params = make(aTHX_ r, s, at_op(aTHX_ r, o, HASH, 20));
    r->atoms[params].taken = TRUE;
    put_pairs(aTHX_ r, s, just(aTHX_ r, params), &given[0]);
    object = at_op(aTHX_ r, o, FIELDS, 21);
    r->atoms[object].taken = TRUE;
    make(aTHX_ r, s, object);
    LET_GO(r, p);
    bless_all(aTHX_ r, s, just(aTHX_ r, object),
              just(aTHX_ r, atom_of_text(aTHX_ r, name)));
    self = one_value(aTHX_ r, ref_to(aTHX_ r, object));
    HOLD(r, q, &self, 1);
    may_die(aTHX_ r, s);
    given[1] = one_value(aTHX_ r, self.first->e.v);
    append(&given[1], one_value(aTHX_ r, ref_to(aTHX_ r, params)));
    call_sub(aTHX_ r, s, code_of(aTHX_ r, sub), &given[1], o, G_VOID);
    for (i = 0; adjust && i < av_count(adjust) && !s->dead && !r->gave_up;
         i++) {
        sub = find_sub(r, (CV *)AvARRAY(adjust)[i]);
        if (!sub) {
            give_up(aTHX_ r, "an ADJUST block of %s, which cannot be read",
                    SvPV_nolen(name));
            break;
        }
        given[1] = one_value(aTHX_ r, self.first->e.v);
        call_sub(aTHX_ r, s, code_of(aTHX_ r, sub), &given[1], o, G_VOID);
    }
    LET_GO(r, q);
    o->fine = fine;
    if (s->dead || r->gave_up)
        return NOTHING;
    may_die(aTHX_ r, s);
    {
        const shape *h = parts(r, s, params);
        SV *left = sv_newmortal();
        int n = 0;
        sv_setpvs(left, "");
        for (i = 0; i < h->n; i++)
            if (!has_atom(r, h->at[i].cells, ABSENT)) {
                Perl_sv_catpvf(aTHX_ left, "%s%" SVf, n++ ? ", " : "",
                               SVfARG(r->atoms[h->at[i].part].text));
            }
        if (SvCUR(left)) {
            complain(aTHX_ r, o,
                     sv_2mortal(Perl_newSVpvf(
                         aTHX_ "Unrecognized parameters for \"%" SVf
                               "\" constructor: %" SVf,
                         SVfARG(name), SVfARG(left))));
            /* perl gives them in any order */
            if (n > 1)
                o->differs = TRUE;
            s->dead = TRUE;
            return NOTHING;
        }
    }
    if (l->parity != 2)
        o->fine = TRUE;
    return self;
}

/* All methods of these objects: code that has an object may call them. */
static set_t
methods_of_all(pTHX_ rhei *r, state *s, set_t things)
{
    set_t to = 0;
    U32 i, k;
    atom a, c;
    int v;
    EACH (r, things, i, a) {
        const leaf *l = leaf_at(r, s, a);
        const set_t classes = l ? l->classes : 0;
        EACH (r, classes, k, c) {
            const sub_t *sub;
            const kin all = c == ABSENT || c == WORLD
                                ? (kin){{NULL}, 0, FALSE, FALSE}
                                : kin_of(aTHX_ r, s, r->atoms[c].text);
            for (sub = r->subs; sub; sub = sub->next) {
                bool is_in = c == WORLD;
                int n;
                for (n = 0; n < all.n; n++)
                    if (all.at[n] == sub->stash)
                        is_in = TRUE;
                if (is_in && !sub->is_main && !sub->is_inner && !sub->is_c
                    && strNE(SvPVX(sub->name), "__ANON__"))
                    to = both(aTHX_ r, to,
                              just(aTHX_ r, code_of(aTHX_ r, sub)));
            }
            /* and those that the program put there */
            for (v = 0; v < r->nvars; v++)
                if (r->vars[v].gv && r->vars[v].name[0] == '&'
                    && r->vars[v].reached) {
                    const set_t now =
                        changed_sub(aTHX_ r, s, (SV *)r->vars[v].gv);
                    bool is_in = c == WORLD;
                    int n;
                    for (n = 0; n < all.n; n++)
                        if (all.at[n] == GvSTASH(r->vars[v].gv))
                            is_in = TRUE;
                    if (is_in)
                        to = both(aTHX_ r, to,
                                  without(aTHX_ r,
                                          without(aTHX_ r, now, ABSENT),
                                          WORLD));
                }
        }
    }
    return to;
}

/* ---- calls of methods */

/* The name that AUTOLOAD gets for a method that perl looks for in its class,
 * or NULL if a class with that parent may have asked too. */
static SV *
name_for_autoload(pTHX_ const rhei *r, HV *stash, SV *method)
{
    SV *class = sv_2mortal(newSVhek(HvNAME_HEK(stash)));
    const HE *kids = PL_isarev ? hv_fetch_ent(PL_isarev, class, 0, 0) : NULL;
    int i;
    if (stash == PL_defstash || strEQ(HvNAME(stash), "UNIVERSAL")
        || (kids && HvTOTALKEYS((HV *)HeVAL(kids))))
        return NULL;
    for (i = 0; i < r->nvars; i++)
        if (r->vars[i].gv && r->vars[i].reached && r->vars[i].name[0] == '@'
            && strEQ(GvNAME(r->vars[i].gv), "ISA"))
            return NULL;
    return sv_2mortal(
        Perl_newSVpvf(aTHX_ "%" SVf "::%" SVf, SVfARG(class), SVfARG(method)));
}

/* surely: perl calls it, so it is not called by its own name. */
static void
set_autoload(pTHX_ rhei *r, state *s, HV *stash, SV *as, bool surely)
{
    SV **gv = hv_fetchs(stash, "AUTOLOAD", 0);
    int i;
    if (gv && isGV_with_GP(*gv))
        for (i = 0; i < r->nvars; i++)
            if (r->vars[i].gv == (GV *)*gv && r->vars[i].reached
                && r->vars[i].name[0] == '$') {
                const set_t cells = lead(aTHX_ r, s, i);
                write_cells(aTHX_ r, s, cells,
                            as ? of_text(aTHX_ r, as)
                            : surely
                                ? of_type(STR)
                                : with_type(aTHX_ r,
                                            contents(aTHX_ r, s, cells), STR));
            }
}

/* The methods that UNIVERSAL has, and what else is written in C. NULL: there
 * is no rule. */
static bool
written_in_c(pTHX_ rhei *r, state *s, op_t *o, const CV *cv, items args,
             items *gave)
{
    GV *gv = CvGV(cv);
    const char *pack = gv && GvSTASH(gv) ? HvNAME(GvSTASH(gv)) : "",
               *name = gv ? GvNAME(gv) : "";
    HV *stash = CvSTASH(cv);
    if (CvCONST(cv)) {
        SV *sv = (SV *)CvXSUBANY(cv).any_ptr;
        items all = NOTHING;
        SSize_t i;
        if (SvTYPE(sv) != SVt_PVAV)
            *gave = one_value(aTHX_ r, value_before(aTHX_ r, sv, name));
        else { /* several, of which a scalar gets the last */
            const bool is_list = want_of(r, o) == G_LIST;
            for (i = is_list || !av_count((AV *)sv) ? 0
                                                    : av_top_index((AV *)sv);
                 i < (SSize_t)av_count((AV *)sv); i++)
                append(&all,
                       one_value(
                           aTHX_ r,
                           value_before(aTHX_ r, AvARRAY((AV *)sv)[i], name)));
            if (!all.first && !is_list)
                all = value(aTHX_ r, UNDEF);
            *gave = all;
        }
        return TRUE;
    }
    if (stash && HvSTASH_IS_CLASS(stash) && strEQ(name, "new")) {
        *gave = construct(aTHX_ r, s, o, stash, args);
        return TRUE;
    }
    if (strEQ(pack, "UNIVERSAL")) {
        const list_t *l = read_list(aTHX_ r, s, args);
        const value_t of = l->n ? l->at[0].v : of_type(UNDEF),
                      which = l->n > 1 ? l->at[1].v : of_type(UNDEF);
        if (strEQ(name, "isa") || strEQ(name, "DOES")) {
            *gave = value(aTHX_ r, BOOL_);
            return TRUE;
        }
        if (strEQ(name, "import") || strEQ(name, "unimport")) {
            *gave = value(aTHX_ r, UNDEF);
            return TRUE;
        }
        if (strEQ(name, "VERSION")) {
            may_die(aTHX_ r, s);
            *gave = value(aTHX_ r, UNDEF | STR);
            return TRUE;
        }
        if (strEQ(name, "can")) {
            const blessing b = blessings(aTHX_ r, s, of);
            set_t classes = b.names, texts, codes = 0;
            ways_in w;
            int i;
            U32 k, n;
            atom c, t;
            bool any;
            no_ways(&w);
            w.misses = b.plain || of.type & UNDEFS;
            if (!known_texts(aTHX_ r, which, &texts)) {
                give_up(aTHX_ r, "a name that is made at run time");
                return TRUE;
            }
            /* SUPER::f */
            EACH (r, texts, n, t)
                if (last_in(aTHX_ r->atoms[t].text, "::")) {
                    give_up(aTHX_ r, "can with a name that has a package");
                    return TRUE;
                }
            any = b.any || of.type & (WILD | KNOWN | GLOB | DUAL);
            if (of.type & TEXTS) {
                set_t named;
                if (!known_texts(aTHX_ r, limit(aTHX_ r, of, TEXTS), &named))
                    any = TRUE;
                else
                    classes = both(aTHX_ r, classes, named);
            }
            if (any)
                EACH (r, texts, n, t)
                    add_named(aTHX_ r, s, PL_defstash, r->atoms[t].text, &w,
                              0);
            EACH (r, classes, k, c)
                EACH (r, texts, n, t)
                    find_method(aTHX_ r, s, r->atoms[c].text, r->atoms[t].text,
                                FALSE, FALSE, &w);
            /* a call of it dies, or perl calls an AUTOLOAD */
            if (w.stub) {
                if (some_sub(r, "AUTOLOAD")) {
                    give_up(
                        aTHX_ r,
                        "a reference to a sub that is not of this program");
                    return TRUE;
                }
                any = TRUE;
            }
            for (i = 0; i < w.n; i++) {
                const sub_t *sub = find_sub(r, w.at[i].cv);
                if (w.at[i].code) {
                    codes = both(aTHX_ r, codes, just(aTHX_ r, w.at[i].code));
                    continue;
                }
                if (!sub && any)
                    continue;
                if (!sub) {
                    give_up(
                        aTHX_ r,
                        "a reference to a sub that is not of this program");
                    return TRUE;
                }
                codes =
                    both(aTHX_ r, codes,
                         just(aTHX_ r, code_for(aTHX_ r, w.at[i].cv, sub)));
            }
            *gave =
                one_value(aTHX_ r, with_type(aTHX_ r, refs_to(aTHX_ r, codes),
                                             any                  ? ANY
                                             : w.misses || w.late ? UNDEF
                                                                  : NONE));
            return TRUE;
        }
    }
    { /* as a method */
        const c_sub *c = c_sub_of(aTHX_ cv, NULL);
        if (c && c->how == '=' && !strpbrk(c->takes, "nwW")) {
            *gave = value(aTHX_ r,
                          c->gives
                              | (strstr(c->name, "catfile")
                                         && list_of(aTHX_ r, args)->always < 2
                                     ? UNDEF
                                     : NONE));
            return TRUE;
        }
    }
    return FALSE;
}

static items
method_call(pTHX_ rhei *r, state *s, op_t *o, op_t *first, op_t *last)
{
    items *each, args = NOTHING, gave = NOTHING;
    op_t *k, *of = first;
    value_t v, fits, which = NOTHING_YET;
    blessing b;
    set_t classes, names, codes = 0, given_classes = 0;
    ways_in w;
    pin p;
    U32 i, n;
    int j;
    atom c, t;
    state *met = NULL;
    const int want = want_of(r, o);
    bool by_name = FALSE, any = FALSE, outside = FALSE;
    if (of && (of->type == OP_PUSHMARK || (of->type == OP_NULL && !of->first)))
        of = of->sibling;
    if (!of || of == last) {
        no_rule(aTHX_ r, o);
        return NOTHING;
    }
    each = each_of(aTHX_ r, s, first, last);
    if (s->dead)
        return NOTHING;
    for (k = first, i = 0; k != last; k = k->sibling, i++) {
        if (k->type != OP_PUSHMARK && k != of)
            k->has |= of_list(aTHX_ r, s, read_list(aTHX_ r, s, each[i]));
        append(&args, each[i]);
    }
    if (!args.first) {
        may_die(aTHX_ r, s);
        s->dead = TRUE;
        return NOTHING;
    }
    HOLD(r, p, &args, 1);
    if (last->type == OP_METHOD) {
        which = scalar_of(aTHX_ r, s, op(aTHX_ r, s, last->first));
        LET_GO(r, p);
        if (s->dead || r->gave_up)
            return NOTHING;
        if (which.type & REF_)
            EACH (r, which.set, i, c)
                if (r->atoms[c].kind == CODE)
                    codes = both(aTHX_ r, codes, just(aTHX_ r, c));
        if (which.type & WILD)
            outside = TRUE;
        names = 0;
        if (which.type & (TEXTS | UNDEFS) && !(which.type & WILD)
            && !known_texts(aTHX_ r, limit(aTHX_ r, which, ~(type_t)REFS),
                            &names)) {
            give_up(aTHX_ r, "a name that is made at run time");
            return NOTHING;
        }
    }
    else {
        LET_GO(r, p);
        names = just(aTHX_ r, atom_of_text(aTHX_ r, last->method));
    }
    EACH (r, names, i, c)
        if (last_in(aTHX_ r->atoms[c].text, "AUTOLOAD"))
            by_name = TRUE;
    o->method =
        names && r->sets[names].n == 1
                && (!o->method
                    || o->method == r->atoms[r->sets[names].at[0]].text)
            ? r->atoms[r->sets[names].at[0]].text
            : newSVpvs_flags("", SVs_TEMP);
    if (!SvCUR(o->method))
        o->method = keep_text(aTHX_ r, newSVpvs(""));
    no_ways(&w);
    n = of == first ? 0 : 1;
    /* a block gives a list: the first is the object */
    if (each[n].first != each[n].last || !each[n].last
        || each[n].last->kind != ONE) {
        if (!each[n].first || each[n].first->kind != ONE) {
            give_up(aTHX_ r, "a method of what a list gives");
            return NOTHING;
        }
        each[n] = one_entry(aTHX_ r, each[n].first->e);
    }
    v = scalar_of(aTHX_ r, s, each[n]);
    if (names) {
        b = blessings(aTHX_ r, s, v);
        const type_t is = look(r, s, v);
        takes(of, o, r->is_loose && is & OBJECT ? is & ~(type_t)PLAIN : is,
              UNDEFS | (PLAIN & ~GREF), 0);
        classes = b.names;
        any = b.any;
        /* a method of IO::File, which perl loads */
        if (v.type & (GLOB | GREF) || look(r, s, v) & GREF)
            outside = TRUE;
        if (v.type & (TEXTS & ~GLOB)) {
            set_t texts;
            if (known_texts(aTHX_ r, limit(aTHX_ r, v, TEXTS), &texts))
                classes = both(aTHX_ r, classes, texts);
            else
                any = TRUE;
        }
        if (v.type & WILD) {
            const value_t given = {REF_, given_away(aTHX_ r, s)};
            any = outside = TRUE;
            given_classes = blessings(aTHX_ r, s, given).names;
        }
        EACH (r, names, n, t) {
            SV *name = r->atoms[t].text;
            const char *at = SvPV_nolen(name), *end = SvEND(name),
                       *colon = last_in(aTHX_ name, "::");
            bool is_super = last->is_super;
            SV *start = last->klass;
            /* the name says where to look */
            if (colon) {
                const U32 flags = SVs_TEMP | SvUTF8(name);
                start = newSVpvn_flags(at, colon - at, flags);
                name = newSVpvn_flags(colon + 2, end - colon - 2, flags);
                if (strEQ(SvPVX(start), "SUPER")) {
                    is_super = TRUE;
                    start = sv_2mortal(newSVhek(HvNAME_HEK(o->stash)));
                }
            }
            if (start || is_super) {
                find_method(aTHX_ r, s,
                            start ? start
                                  : sv_2mortal(newSVhek(HvNAME_HEK(o->stash))),
                            name, is_super, TRUE, &w);
                continue;
            }
            EACH (r, classes, i, c) {
                SV *class = r->atoms[c].text;
                GV *io = gv_fetchsv(class, 0, SVt_PVIO);
                const bool alone = !any && r->sets[classes].n == 1 && !b.plain
                                   && !(v.type & UNDEFS);
                bool missed = w.misses;
                if (!SvCUR(class)) {
                    is_lost(aTHX_ r, o, alone,
                            Perl_newSVpvf(
                                aTHX_
                                "Can't call method \"%" SVf
                                "\" without a package or object reference",
                                SVfARG(name)));
                    w.misses = TRUE;
                    continue;
                }
                if (io && isGV_with_GP(io) && GvIOp(io)) {
                    outside = TRUE;
                    continue;
                }
                w.misses = FALSE;
                w.stub = NULL;
                find_method(aTHX_ r, s, class, name, FALSE, TRUE, &w);
                if (w.misses && w.stub)
                    is_lost(aTHX_ r, o, alone && !w.n,
                            Perl_newSVpvf(aTHX_
                                          "Undefined subroutine &%s::%" SVf
                                          " called",
                                          HvNAME(w.stub), SVfARG(name)));
                else if (w.misses && v.type & WILD
                         && has_atom(r, given_classes, c))
                    NOOP; /* who says that it is one of these? */
                else if (w.misses)
                    is_lost(aTHX_ r, o, alone && !w.n,
                            Perl_newSVpvf(aTHX_
                                          "Can't locate object method \"%" SVf
                                          "\" via package \"%" SVf "\"",
                                          SVfARG(name), SVfARG(class)));
                w.misses |= missed;
            }
            if (any) {
                int n;
                add_named(aTHX_ r, s, PL_defstash, name, &w, 0);
                n = w.n;
                add_named(aTHX_ r, s, PL_defstash,
                          newSVpvs_flags("AUTOLOAD", SVs_TEMP), &w, 0);
                for (; n < w.n; n++)
                    if (!w.at[n].as && w.at[n].in)
                        w.at[n].as =
                            name_for_autoload(aTHX_ r, w.at[n].in, name);
                w.misses = TRUE;
            }
        }
        if (r->gave_up)
            return NOTHING;
        may_die(aTHX_ r, s);
        if (last->klass || last->is_super)
            fits = v;
        else {
            pile to;
            pile_start(&to);
            EACH (r, v.set, i, c)
                if (r->atoms[c].kind == GLOB_
                    || (r->atoms[c].kind != TEXT && leaf_at(r, s, c)
                        && (leaf_at(r, s, c)->classes
                            || content(aTHX_ r, s, c).type & GLOB)))
                    pile_on(aTHX_ &to, &c, 1);
            fits = join(aTHX_ r,
                        limit(aTHX_ r, v,
                              ~(type_t)(UNDEFS | REF_ | (PLAIN & ~GREF))),
                        refs_to(aTHX_ r, pile_done(aTHX_ r, &to)));
        }
        /* it had an object, if it comes back */
        if (fits.type && (fits.type != v.type || fits.set != v.set)) {
            const items *is = &each[of == first ? 0 : 1];
            if (is->last && is->last->kind == ONE && !codes)
                know(aTHX_ r, s, is->last, fits);
        }
    }
    may_die(aTHX_ r, s);
    if (r->apart && any)
        return not_followed(aTHX_ r, s, o, want);
    if (w.n || codes || outside)
        o->found = TRUE;
    EACH (r, codes, i, c) {
        state *way = copy_state(aTHX_ r, s);
        const items got = call_sub(aTHX_ r, way, c, &args, o, want);
        if (r->gave_up) {
            s->dead = TRUE;
            return NOTHING;
        }
        if (way->dead)
            continue;
        if (!met) {
            met = way;
            gave = got;
        }
        else
            gave = ways_meet(aTHX_ r, met, way, gave, got);
    }
    for (j = 0; j < w.n + (outside ? 1 : 0); j++) {
        state *way = copy_state(aTHX_ r, s);
        items got = NOTHING;
        const sub_t *sub = j < w.n && !c_sub_of(aTHX_ w.at[j].cv, NULL)
                               ? find_sub(r, w.at[j].cv)
                               : NULL;
        if (j == w.n)
            got = unseen(aTHX_ r, way, args, o, want);
        else if (w.at[j].code) {
            r->share = any;
            r->is_crowd = w.n > MOST_APART;
            got = call_sub(aTHX_ r, way, w.at[j].code, &args, o, want);
        }
        else if (sub) {
            if (w.at[j].as
                || (any && strEQ(GvNAME(CvGV(w.at[j].cv)), "AUTOLOAD")))
                set_autoload(aTHX_ r, way, GvSTASH(CvGV(w.at[j].cv)),
                             w.at[j].as, !by_name);
            r->share = any;
            r->is_crowd = w.n > MOST_APART;
            got = call_sub(aTHX_ r, way, code_for(aTHX_ r, w.at[j].cv, sub),
                           &args, o, want);
        }
        else if (!written_in_c(aTHX_ r, way, o, w.at[j].cv, args, &got)) {
            GV *gv = CvGV(w.at[j].cv);
            if (any && CvISXSUB(w.at[j].cv)) {
                got = unseen(aTHX_ r, way, args, o, want);
            }
            else
                give_up(aTHX_ r,
                        "a call of %s::%s, which is no sub of this program",
                        HvNAME(GvSTASH(gv)), GvNAME(gv));
        }
        if (r->gave_up) {
            s->dead = TRUE;
            return NOTHING;
        }
        if (way->dead)
            continue;
        if (!met) {
            met = way;
            gave = got;
        }
        else
            gave = ways_meet(aTHX_ r, met, way, gave, got);
    }
    if (!met) {
        s->dead = TRUE;
        return NOTHING;
    }
    *s = *met;
    may_die(aTHX_ r, s);
    return gave;
}

/* ---- operators that take values */

/* A string that is made of two others. If their texts are known, so is its
 * own, but an op that gives too many of them says no more. */
static value_t
longer_text(pTHX_ rhei *r, op_t *o, value_t a, value_t b)
{
    set_t one, two, to = 0;
    U32 i, k;
    atom p, q;
    value_t v = of_type(STR);
    if (!known_texts(aTHX_ r, a, &one) || !known_texts(aTHX_ r, b, &two)
        || r->sets[one].n * r->sets[two].n > MOST_TEXTS
        || r->sets[o->made].n > 4 * MOST_TEXTS)
        return v;
    EACH (r, one, i, p)
        EACH (r, two, k, q) {
            SV *text = newSVsv_flags(r->atoms[p].text, SVs_TEMP | SV_GMAGIC);
            if (SvCUR(text) + SvCUR(r->atoms[q].text) > 200)
                return v;
            sv_catsv(text, r->atoms[q].text);
            to = both(aTHX_ r, to, just(aTHX_ r, atom_of_text(aTHX_ r, text)));
        }
    o->made = both(aTHX_ r, o->made, to);
    if (!to)
        return v;
    v.type |= LISTED;
    v.set = to;
    return v;
}

/* Does the operator only convert its other operand with this one? */
static bool
changes_nothing(U16 type, const op_t *with, bool is_right)
{
    switch (type) {
    case OP_CONCAT:
        return with->unit == '"';
    case OP_ADD:
    case OP_I_ADD:
        return with->unit == '0';
    case OP_MULTIPLY:
    case OP_I_MULTIPLY:
        return with->unit == '1';
    case OP_SUBTRACT:
    case OP_I_SUBTRACT:
        return is_right && with->unit == '0';
    case OP_DIVIDE:
    case OP_I_DIVIDE:
        return is_right && with->unit == '1';
    default:
        return FALSE;
    }
}

/* May this be a version, whose operators are its own? $^V is one, and what may
 * be any reference is taken for one beside v5.44. */
static bool
is_a_version(const rhei *r, const op_t *k, type_t t, const op_t *with)
{
    return (with->is_vstring && t & WILD)
           || (k->var >= 0 && r->vars[k->var].perls
               && strEQ(r->vars[k->var].name, "$^V"));
}

static items
binary(pTHX_ rhei *r, state *s, op_t *o, bool is_string)
{
    op_t *a = o->first, *b = a ? a->sibling : NULL;
    const type_t bad = is_string ? NOT_A_STRING : NOT_A_NUMBER,
                 may = is_string ? MAYBE_STRING : MAYBE_NUMBER;
    /* (a.b).c is stacked too, but writes to nothing that has a name */
    const bool is_assign = o->flags & OPf_STACKED && a && a->flags & OPf_MOD;
    const bool from_undef =
        is_assign
        && (o->type == OP_ADD || o->type == OP_SUBTRACT || o->type == OP_CONCAT
            || o->type == OP_I_ADD || o->type == OP_I_SUBTRACT);
    items *is;
    value_t va, vb, v;
    type_t ta, tb;
    if (!b) {
        no_rule(aTHX_ r, o);
        return NOTHING;
    }
    is = each_of(aTHX_ r, s, a, b->sibling);
    if (s->dead)
        return NOTHING;
    va = scalar_of(aTHX_ r, s, is[0]);
    if (!is_string)
        converted(aTHX_ r, s, is[0]);
    vb = scalar_of(aTHX_ r, s, is[1]);
    ta = look(r, s, va);
    tb = look(r, s, vb);
    /* are they the same thing? */
    if ((o->type == OP_EQ || o->type == OP_NE) && ta & (WILD | KNOWN)
        && tb & (WILD | KNOWN)) {
        ta = (ta & ~(WILD | KNOWN)) | STR;
        tb = (tb & ~(WILD | KNOWN)) | STR;
    }
    takes(a, o, ta, from_undef ? bad & ~UNDEFS : bad, may);
    takes(b, o, tb, bad, may);
    if (!is_assign) {
        a->is_meant = changes_nothing(o->type, b, TRUE)
                      || (!is_string && is_a_version(r, b, tb, a));
        b->is_meant = changes_nothing(o->type, a, FALSE)
                      || (!is_string && is_a_version(r, a, ta, b));
    }
    if (!is_string)
        converted(aTHX_ r, s, is[1]);
    v = of_type(sum_of(o->type, look(r, s, va), look(r, s, vb)));
    if (o->type == OP_CONCAT && !is_assign)
        v = longer_text(aTHX_ r, o, va, vb);
    if (!is_assign)
        return result(aTHX_ r, s, o, v);
    if (!is[0].last || is[0].last->kind != ONE || !is[0].last->e.cells) {
        give_up(aTHX_ r, "%s with = to no variable", PL_op_name[o->type]);
        return NOTHING;
    }
    if (a->var >= 0 && r->vars[a->var].perls) {
        give_up(aTHX_ r, "a write to %s", r->vars[a->var].name);
        return NOTHING;
    }
    write_item(aTHX_ r, s, is[0].last, v);
    return is[0];
}

static items
step(pTHX_ rhei *r, state *s, op_t *o, bool is_up, bool is_post)
{
    const items is = op(aTHX_ r, s, o->first);
    value_t v;
    type_t t;
    if (s->dead)
        return NOTHING;
    if (!is.last || is.last->kind != ONE || !is.last->e.cells) {
        give_up(aTHX_ r, "%s of no variable", PL_op_name[o->type]);
        return NOTHING;
    }
    if (o->first->var >= 0 && r->vars[o->first->var].perls) {
        give_up(aTHX_ r, "a write to %s", r->vars[o->first->var].name);
        return NOTHING;
    }
    /* perl does not warn about a string here */
    v = taken(aTHX_ r, s, o->first, o, is, WILD | KNOWN, MAYBE_NUMBER);
    t = v.type & ~(LISTED | CLEAN);
    write_item(aTHX_ r, s, is.last, of_type(step_of(t, is_up, FALSE)));
    if (!is_post)
        return is;
    return result(
        aTHX_ r, s, o,
        is_up && t & UNDEFS
            ? with_type(aTHX_ r, limit(aTHX_ r, v, ~(type_t)UNDEFS), INT)
            : v);
}

/* All strings that are joined in one expression are one op, which may write
 * the result to a variable. */
static items
join_strings(pTHX_ rhei *r, state *s, op_t *o)
{
    const bool is_append = cBOOL(o->private & OPpMULTICONCAT_APPEND),
               has_target = cBOOL(o->flags & OPf_STACKED);
    op_t *k, *target = NULL;
    items *is = TAKE(&r->scratch, kids(o->first), items);
    pin p;
    int i, n = 0;
    value_t v = of_text(aTHX_ r, newSVpvs_flags("", SVs_TEMP));
    HOLD(r, p, is, kids(o->first));
    for (k = o->first, i = 0; k; k = k->sibling, i++) {
        /* a constant, which is in the op now */
        if (k->type == OP_NULL && !k->first)
            continue;
        if (has_target && (is_append ? k == o->first : !k->sibling)) {
            target = k;
            continue;
        }
        if (k->type == OP_NULL && k->was == OP_PADSV)
            continue;
        is[i] = op(aTHX_ r, s, k);
        if (s->dead)
            break;
    }
    LET_GO(r, p);
    if (s->dead)
        return NOTHING;
    for (k = o->first, i = 0; k;
         k = k->sibling, i++) /* all are there before the first is read */
        if (is[i].last) {
            const value_t part =
                taken(aTHX_ r, s, k, o, is[i], NOT_A_STRING, MAYBE_STRING);
            k->is_meant = o->is_plain;
            if (!o->between)
                continue;
            if (o->between[n])
                v = longer_text(aTHX_ r, o, v,
                                of_text(aTHX_ r, o->between[n]));
            v = longer_text(aTHX_ r, o, v, part);
            n++;
        }
    if (o->between && o->between[n])
        v = longer_text(aTHX_ r, o, v, of_text(aTHX_ r, o->between[n]));
    if (!o->between || !(v.type & LISTED))
        v = of_type(STR);
    else
        v.type = STR | LISTED;
    /* $x .= '...', where perl has $x as a part of this op */
    if (!target && is_append && o->var >= 0) {
        const value_t was = contents(aTHX_ r, s, lead(aTHX_ r, s, o->var));
        op_t *old = o->first;
        while (old && !(old->type == OP_NULL && old->was == OP_PADSV))
            old = old->sibling;
        if (old) {
            old->var = o->var;
            takes(old, o, look(r, s, was), WILD | KNOWN, NONE);
        }
        v = of_type(STR);
    }
    if (!target)
        return result(aTHX_ r, s, o, v);
    if (is_append) {
        const items to = target_of(aTHX_ r, s, target);
        if (s->dead || r->gave_up)
            return NOTHING;
        taken(aTHX_ r, s, target, o, to, WILD | KNOWN, MAYBE_STRING);
        write_item(aTHX_ r, s, to.last, of_type(STR));
        return to;
    }
    return assign_to(aTHX_ r, s, target, one_value(aTHX_ r, v));
}

/* A handler in %SIG may get these references. */
static void throw(pTHX_ rhei * r, value_t v)
{
    v = limit(aTHX_ r, v, REFS);
    if (!v.type)
        return;
    tell_deed(aTHX_ r, IS_THROWN, NULL, v, NULL, 0, FALSE);
    v = join(aTHX_ r, r->thrown, v);
    if (v.type == r->thrown.type && v.set == r->thrown.set)
        return;
    mark_taken(r, v.set);
    r->thrown = v;
    r->late_grew = news(r);
}

static items
print(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *k = o->first;
    items *is;
    /* perl reads nothing for a handle that is closed */
    bool is_sure = !r->turns;
    if (k && k->type == OP_PUSHMARK)
        k = k->sibling;
    /* a handle comes first */
    if (o->flags & OPf_STACKED) {
        const op_t *named = k->type == OP_RV2GV && k->first ? k->first : k;
        GV *gv = named->type == OP_GV && named->callee
                         && isGV_with_GP(named->callee)
                     ? (GV *)named->callee
                     : NULL;
        if (gv && !(GvIO(gv) && IoOFP(GvIOp(gv)))
            && !(r->opens
                 && hv_exists(r->opens, (const char *)&named->callee,
                              sizeof(named->callee)))) {
            give_up(aTHX_ r, "print to %s, which is not open for that",
                    GvNAME(gv));
            return NOTHING;
        }
        is_sure = gv && GvIO(gv) && IoOFP(GvIOp(gv)) && !r->turns;
        use_handle(aTHX_ r, s, o, k, FALSE);
        if (s->dead || r->gave_up)
            return NOTHING;
        k = k->sibling;
    }
    is = each_of(aTHX_ r, s, k, NULL);
    if (s->dead)
        return NOTHING;
    /* print gets the variables, as they are now */
    for (; k; k = k->sibling, is++) {
        const list_t *l = read_list(aTHX_ r, s, *is);
        takes(k, o,
              of_list(aTHX_ r, s, l) | MAYBE_NONE(l)
                  | (is_sure || o->type == OP_WARN ? NONE : DUAL),
              o->type == OP_WARN   ? UNDEFS
              : o->type == OP_PRTF ? UNDEFS
                                   : NOT_A_STRING,
              MAYBE_STRING);
        if (o->type == OP_PRTF)
            all_converted(aTHX_ r, s, *is);
        if (o->type == OP_WARN)
            throw(aTHX_ r, list_any(aTHX_ r, l).v);
    }
    return value(aTHX_ r, o->type == OP_WARN ? TRUE_ : TRUE_ | UNDEF);
}

/* -- the functions of arrays and hashes */

static items
push_or_unshift(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *k = o->first ? o->first->sibling : NULL;
    items all[2];
    pin p;
    list_t *l;
    U32 i;
    atom a;
    if (!k || !is_holder(k)) {
        no_rule(aTHX_ r, o);
        return NOTHING;
    }
    all[0] = holders(aTHX_ r, s, k);
    all[1] = NOTHING;
    HOLD(r, p, all, 1);
    all[1] = all_of(aTHX_ r, s, k->sibling);
    LET_GO(r, p);
    if (s->dead || r->gave_up)
        return NOTHING;
    all[1] = settle(aTHX_ r, s, all[1]);
    HOLD(r, p, all, 2);
    l = read_list(aTHX_ r, s, all[1]);
    if (o->type == OP_PUSH)
        push_list(aTHX_ r, s, all[0].first->e.cells, l);
    else
        EACH (r, all[0].first->e.cells, i,
              a) { /* the new ones, and then those that were there */
            const shape *was = parts(r, s, a);
            bool exact;
            const U32 least = least_of(r, s, a, &exact);
            const bool sure = l->n == l->always && !l->more
                              && r->sets[all[0].first->e.cells].n == 1
                              && !r->atoms[a].many && l->n + was->n < MOST_AT;
            shape *to;
            U32 k;
            PERL_UNUSED_VAR(least);
            if (a == WORLD) {
                write_cells(aTHX_ r, s, just(aTHX_ r, WORLD),
                            list_any(aTHX_ r, l).v);
                continue;
            }
            /* any of them at any place */
            if (!sure) {
                const entry e = list_any(aTHX_ r, l);
                const set_t cells =
                    vivify_part(aTHX_ r, s, a, THE_REST, FALSE);
                shape *mixed = new_shape(aTHX_ r, was->n);
                mixed->rest = both(aTHX_ r, cells,
                                   just(aTHX_ r, atom_by(aTHX_ r, BY_PART,
                                                         CELL, a, THE_REST)));
                for (k = 0; k < was->n; k++) {
                    mixed->at[k].part = k;
                    mixed->at[k].cells = has_atom(r, was->at[k].cells, ABSENT)
                                             ? maybe_not(aTHX_ r, mixed->rest)
                                             : mixed->rest;
                }
                put_shape(aTHX_ r, s, a, mixed);
                write_cells(aTHX_ r, s,
                            just(aTHX_ r,
                                 atom_by(aTHX_ r, BY_PART, CELL, a, THE_REST)),
                            e.v);
                continue;
            }
            to = new_shape(aTHX_ r, l->n + was->n);
            to->rest = was->rest;
            Copy(was->at, to->at + l->n, was->n, part_t);
            for (k = l->n; k < to->n; k++)
                to->at[k].part = k;
            for (k = 0; k < l->n; k++) {
                atom cell = new_cell(aTHX_ r, s, a, was->n + k);
                to->at[k].part = k;
                to->at[k].cells = just(aTHX_ r, cell);
                write_cells(aTHX_ r, s, to->at[k].cells, l->at[k].v);
                { /* so that the next one gets another cell */
                    shape *so_far = new_shape(aTHX_ r, was->n + k + 1);
                    Copy(was->at, so_far->at, was->n, part_t);
                    for (i = 0; i <= k; i++) {
                        so_far->at[was->n + i].part = was->n + i;
                        so_far->at[was->n + i].cells = to->at[i].cells;
                    }
                    so_far->rest = was->rest;
                    put_shape(aTHX_ r, s, a, so_far);
                }
            }
            put_shape(aTHX_ r, s, a, to);
            break;
        }
    LET_GO(r, p);
    return one_value(aTHX_ r, count_of(aTHX_ r, s, all[0].first->e.cells));
}

/* shift and pop: the array without that one, which the op gives. */
/* What shift, pop or delete gives. Where there was none it is an undef like
 * any other, not a part that is missing. */
static entry
taken_out(pTHX_ rhei *r, const state *s, const entry *e)
{
    entry to = fix(aTHX_ r, s, e);
    if (has_atom(r, to.cells, ABSENT)) {
        to.cells = without(aTHX_ r, to.cells, ABSENT);
        to.mixed = TRUE;
    }
    return to;
}

static items
shift_or_pop(pTHX_ rhei *r, state *s, op_t *o)
{
    const bool is_shift = o->type == OP_SHIFT;
    op_t *k = o->first;
    items from;
    set_t cells = 0, in;
    U32 i;
    atom a;
    if (k && !is_holder(k)) {
        no_rule(aTHX_ r, o);
        return NOTHING;
    }
    if (k)
        from = holders(aTHX_ r, s, k);
    else if (r->here->is_main)
        from = cells_at(aTHX_ r, lead(aTHX_ r, s, r->argv), 0, 0);
    else
        from = cells_at(aTHX_ r, lead(aTHX_ r, s, r->args), 0, 0);
    if (s->dead || r->gave_up)
        return NOTHING;
    in = from.first->e.cells;
    EACH (r, in, i, a) {
        const shape *was = parts(r, s, a);
        shape *to;
        bool exact;
        const U32 least = least_of(r, s, a, &exact);
        U32 n = was->n, j;
        if (a == ABSENT)
            continue;
        if (a == WORLD) {
            cells = both(aTHX_ r, cells, just(aTHX_ r, WORLD));
            continue;
        }
        if (is_shift) {
            cells = both(aTHX_ r, cells, cells_of_part(aTHX_ r, s, a, 0));
            to = new_shape(aTHX_ r, n ? n - 1 : 0);
            for (j = 0; j < to->n; j++) {
                to->at[j].part = j;
                to->at[j].cells = was->at[j + 1].cells;
            }
        }
        else {
            const U32 from_here = least ? least - 1 : 0;
            for (j = from_here; j < n; j++)
                cells = both(aTHX_ r, cells,
                             without(aTHX_ r, was->at[j].cells, ABSENT));
            cells = both(aTHX_ r, cells, was->rest);
            if (!least)
                cells = maybe_not(aTHX_ r, cells);
            to = new_shape(aTHX_ r, exact ? (n ? n - 1 : 0) : n);
            for (j = 0; j < to->n; j++) {
                to->at[j] = was->at[j];
                if (j >= from_here)
                    to->at[j].cells = maybe_not(aTHX_ r, to->at[j].cells);
            }
        }
        to->rest = was->rest;
        if (r->sets[in].n > 1 || r->atoms[a].many) {
            const bool grew = r->grew;
            put_shape(aTHX_ r, s, a, meet_arrays(aTHX_ r, was, to));
            r->grew = grew;
        }
        else
            put_shape(aTHX_ r, s, a, to);
    }
    if (!cells)
        cells = just(aTHX_ r, ABSENT);
    from = cells_at(aTHX_ r, cells, 0, 0);
    from.first->e = taken_out(aTHX_ r, s, &from.first->e);
    return from;
}

/* splice: afterwards any of the old and new ones may be at any place. */
static items
splice_rule(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *k = o->first ? o->first->sibling : NULL, *b;
    items all[2], *is;
    pin p;
    entry e, new = NO_ENTRY;
    U32 i, n = 0;
    atom a;
    if (!k || !is_holder(k)) {
        no_rule(aTHX_ r, o);
        return NOTHING;
    }
    all[0] = holders(aTHX_ r, s, k);
    HOLD(r, p, all, 1);
    is = each_of(aTHX_ r, s, k->sibling, NULL);
    LET_GO(r, p);
    if (s->dead || r->gave_up)
        return NOTHING;
    for (b = k->sibling; b; b = b->sibling, is++, n++) {
        if (n < 2 && is->first && is->first->kind == ONE)
            index_of(aTHX_ r, s, b, o, *is, FALSE);
        else {
            const entry some = list_any(aTHX_ r, read_list(aTHX_ r, s, *is));
            new = join_entries(aTHX_ r, &new, &some);
        }
    }
    e = list_any(
        aTHX_ r,
        list_of(aTHX_ r, elements_of(aTHX_ r, s, all[0].first->e.cells)));
    mark_taken(r, e.cells);
    all[1] = any_number(aTHX_ r, fix(aTHX_ r, s, &e));
    HOLD(r, p, all, 2);
    EACH (r, all[0].first->e.cells, i, a)
        if (a != WORLD) {
            const atom cell = atom_by(aTHX_ r, BY_PART, CELL, a, THE_REST);
            shape *to = new_shape(aTHX_ r, 0);
            to->rest = without(aTHX_ r, cells_in(aTHX_ r, s, a), ABSENT);
            if (new.v.type) {
                to->rest = both(aTHX_ r, to->rest, just(aTHX_ r, cell));
                put_value(aTHX_ r, s, cell,
                          leaf_at(r, s, cell)
                              ? join(aTHX_ r, content(aTHX_ r, s, cell), new.v)
                              : new.v);
                if (new.v.type &REF_)
                    mark_taken(r, texts_only(aTHX_ r, new.v.set, FALSE));
            }
            put_shape(aTHX_ r, s, a, to);
        }
    LET_GO(r, p);
    if (want_of(r, o) == G_LIST)
        return e.cells ? all[1] : NOTHING;
    return one_value(aTHX_ r,
                     with_type(aTHX_ r, read_entry(aTHX_ r, s, &e), UNDEF));
}

static entry
any_key(pTHX_ rhei *r, const state *s, set_t hashes, bool *some, U32 *sure)
{
    value_t v = NOTHING_YET;
    U32 i, k;
    atom h;
    *some = FALSE;
    *sure = MOST_LIST;
    EACH (r, hashes, i, h) {
        const shape *all = parts(r, s, h);
        U32 n = 0;
        if (h == WORLD) {
            *some = TRUE;
            *sure = 0;
            v = of_type(STR);
            continue;
        }
        for (k = 0; k < all->n; k++) {
            v = join(aTHX_ r, v, key_value(aTHX_ r, all->at[k].part));
            if (!has_atom(r, all->at[k].cells, ABSENT))
                n++;
        }
        if (all->rest)
            v = join(aTHX_ r, v, of_type(STR));
        if (all->n || all->rest)
            *some = TRUE;
        if (r->atoms[h].many)
            n = 0;
        if (n < *sure)
            *sure = n;
    }
    return entry_of(v);
}

/* keys, values and each, of a hash or an array */
static items
keys_of(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *k = o->first;
    items in;
    set_t from, cells = 0;
    U32 i, sure;
    atom a;
    bool some, on_hash;
    entry key, v;
    list_t *l;
    const int want = want_of(r, o);
    if (!k || !is_holder(k) || k->sibling) {
        no_rule(aTHX_ r, o);
        return NOTHING;
    }
    if (match_holder(r, k) && (o->type == OP_KEYS || o->type == OP_VALUES))
        return want != G_LIST
                   ? value(aTHX_ r, INT)
                   : any_number(
                         aTHX_ r,
                         entry_of(of_type(
                             o->type == OP_KEYS || match_holder(r, k)[1] == '+'
                                 ? STR
                                 : WILD)));
    on_hash = is_hash(k);
    in = holders(aTHX_ r, s, k);
    if (s->dead || r->gave_up)
        return NOTHING;
    from = in.first->e.cells;
    if (on_hash)
        key = any_key(aTHX_ r, s, from, &some, &sure);
    else {
        l = list_of(aTHX_ r, elements_of(aTHX_ r, s, from));
        key = entry_of(of_type(INT));
        some = l->n || l->more;
        sure = l->always;
    }
    EACH (r, from, i, a)
        cells = both(aTHX_ r, cells, cells_in(aTHX_ r, s, a));
    v = entry_at(cells);
    l = new_list(aTHX_ r);
    if (o->type == OP_EACH || o->type == OP_AEACH) {
        if (want != G_LIST)
            return one_value(aTHX_ r, with_type(aTHX_ r, key.v, UNDEF));
        if (!some)
            return NOTHING;
        l->n = 2;
        l->at[0] = key;
        l->at[1] = v;
        return a_list(aTHX_ r, l);
    }
    if (want != G_LIST)
        return one_value(aTHX_ r, count_of(aTHX_ r, s, from));
    if (!some)
        return NOTHING;
    if (o->type == OP_VALUES || o->type == OP_AVALUES)
        key = v;
    l->n = l->always = sure;
    for (i = 0; i < sure; i++)
        l->at[i] = key;
    l->rest[0] = l->rest[1] = key;
    l->more = TRUE;
    l->parity = 3;
    return a_list(aTHX_ r, l);
}

static items
delete_part(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *k = o->first;
    items in, is, all = NOTHING;
    list_t *l;
    U32 i, j;
    atom h, t;
    const bool one_key = k && (k->was == OP_HELEM || k->was == OP_AELEM);
    if (!k || k->sibling || (!one_key && k->was != OP_HSLICE)
        || o->private & OPpLVAL_INTRO) {
        no_rule(aTHX_ r, o);
        return NOTHING;
    }
    {
        op_t *a = one_key ? k->first : k->first->sibling, *b = a->sibling,
             *holder = one_key ? a : b, *keys = one_key ? b : a;
        items both_is[2];
        pin p;
        if (!is_holder(holder)) {
            no_rule(aTHX_ r, o);
            return NOTHING;
        }
        both_is[0] = holders(aTHX_ r, s, holder);
        HOLD(r, p, both_is, 1);
        is = op(aTHX_ r, s, keys);
        LET_GO(r, p);
        if (s->dead || r->gave_up)
            return NOTHING;
        in = both_is[0];
        l = read_list(aTHX_ r, s, is);
        if (!is_hash(holder))
            all_converted(aTHX_ r, s, is);
        takes(keys, o, of_list(aTHX_ r, s, l) | MAYBE_NONE(l),
              is_hash(holder) ? NOT_A_STRING : NOT_A_NUMBER,
              is_hash(holder) ? MAYBE_STRING : MAYBE_NUMBER);
    }
    for (i = 0; i < l->n + 2; i++) {
        const value_t key = i < l->n ? l->at[i].v : l->rest[i - l->n].v;
        items one;
        set_t texts;
        U32 n;
        if (!key.type)
            continue;
        one = element(aTHX_ r, s, in.first, key, FALSE);
        one.first->path = 0;
        one.first->e = taken_out(aTHX_ r, s, &one.first->e);
        append(&all, one);
        EACH (r, in.first->e.cells, j, h) {
            const bool sure = r->sets[in.first->e.cells].n == 1
                              && !r->atoms[h].many && i < l->always;
            if (h == WORLD || h == ABSENT)
                continue;
            /* any of them may be gone */
            if (r->atoms[h].kind == ARRAY
                || !known_texts(aTHX_ r, key, &texts)) {
                lose_any(aTHX_ r, s, h);
                continue;
            }
            EACH (r, texts, n, t) {
                const set_t was = cells_of_part(aTHX_ r, s, h, t);
                put_part(aTHX_ r, s, h, t,
                         sure && r->sets[texts].n == 1
                             ? just(aTHX_ r, ABSENT)
                             : maybe_not(aTHX_ r, was));
            }
        }
    }
    if (one_key || want_of(r, o) == G_LIST)
        return all;
    return one_value(aTHX_ r, scalar_of(aTHX_ r, s, all));
}

/* ---- functions that take strings and numbers and give one value. n: numbers.
 * s: strings. *: all the rest are. u: undef gives undef, without a warning. */

typedef struct {
    OPCODE type;
    const char *takes;
    type_t gives;
} simple;

static const simple *
simple_rule(OPCODE type)
{
    static const simple ALL[] = {{OP_LENGTH, "u", INT},
                                 {OP_UC, "s", STR},
                                 {OP_LC, "s", STR},
                                 {OP_UCFIRST, "s", STR},
                                 {OP_LCFIRST, "s", STR},
                                 {OP_FC, "s", STR},
                                 {OP_QUOTEMETA, "s", STR},
                                 {OP_INDEX, "ssn", INT},
                                 {OP_RINDEX, "ssn", INT},
                                 {OP_ORD, "s", INT},
                                 {OP_CHR, "n", STR},
                                 {OP_SPRINTF, "sa*", STR},
                                 {OP_ABS, "n", INT | FLOAT},
                                 {OP_INT, "n", INT | INF_ | NAN_},
                                 {OP_SQRT, "n", FLOAT},
                                 {OP_SIN, "n", FLOAT},
                                 {OP_COS, "n", FLOAT},
                                 {OP_ATAN2, "nn", FLOAT},
                                 {OP_EXP, "n", FLOAT},
                                 {OP_LOG, "n", FLOAT},
                                 {OP_HEX, "s", INT | INF_},
                                 {OP_OCT, "s", INT | INF_},
                                 {OP_RAND, "n", FLOAT},
                                 {OP_SRAND, "n", STR | DUAL},
                                 {OP_TIME, "", INT},
                                 {OP_BIT_AND, "nn", INT | STR},
                                 {OP_BIT_OR, "nn", INT | STR},
                                 {OP_BIT_XOR, "nn", INT | STR},
                                 {OP_NBIT_AND, "nn", INT},
                                 {OP_NBIT_OR, "nn", INT},
                                 {OP_NBIT_XOR, "nn", INT},
                                 {OP_NCOMPLEMENT, "n", INT},
                                 {OP_SBIT_AND, "ss", STR},
                                 {OP_SBIT_OR, "ss", STR},
                                 {OP_SBIT_XOR, "ss", STR},
                                 {OP_SCOMPLEMENT, "s", STR},
                                 {OP_COMPLEMENT, "n", INT | STR},
                                 {OP_LEFT_SHIFT, "nn", INT},
                                 {OP_RIGHT_SHIFT, "nn", INT},
                                 {OP_SLEEP, "n", INT},
                                 {OP_PACK, "sa*", STR},
                                 {OP_CRYPT, "ss", STR},
                                 {OP_PROTOTYPE, "a", STR | UNDEF},
                                 {OP_STUDY, "s", BOOL_},
                                 {OP_VEC, "snn", INT},
                                 {OP_CEIL, "n", INT | INF_ | NAN_},
                                 {OP_FLOOR, "n", INT | INF_ | NAN_},
                                 {OP_IS_BOOL, "a", BOOL_},
                                 {OP_IS_WEAK, "a", BOOL_},
                                 {OP_IS_TAINTED, "a", BOOL_},
                                 {OP_SYSTEM, "s*", INT},
                                 {OP_WAIT, "", INT},
                                 {OP_WAITPID, "nn", INT},
                                 {OP_FORK, "", INT | UNDEF},
                                 {OP_KILL, "a*", INT},
                                 {OP_GETPPID, "", INT},
                                 {OP_ALARM, "n", INT | UNDEF},
                                 {OP_UMASK, "n", INT | UNDEF},
                                 {OP_CHDIR, "s", BOOL_},
                                 {OP_MKDIR, "sn", BOOL_ | INT},
                                 {OP_RMDIR, "s", BOOL_ | INT},
                                 {OP_UNLINK, "s*", INT},
                                 {OP_CHMOD, "ns*", INT},
                                 {OP_CHOWN, "nns*", INT},
                                 {OP_UTIME, "mms*", INT},
                                 {OP_RENAME, "ss", BOOL_ | INT},
                                 {OP_LINK, "ss", BOOL_ | INT},
                                 {OP_SYMLINK, "ss", BOOL_ | INT},
                                 {OP_READLINK, "s", STR | UNDEF}};
    unsigned i;
    for (i = 0; i < C_ARRAY_LENGTH(ALL); i++)
        if (ALL[i].type == type)
            return &ALL[i];
    return NULL;
}

/* Does perl hold it as a number, and not as a string that reads as one? | and
 * the like do another thing with two strings. */
static bool
is_held_as_number(const op_t *k, type_t t)
{
    switch (k->type) {
    case OP_CONST:
        return k->is_number;
    case OP_ADD:
    case OP_SUBTRACT:
    case OP_MULTIPLY:
    case OP_DIVIDE:
    case OP_MODULO:
    case OP_POW:
    case OP_INT:
    case OP_HEX:
    case OP_OCT:
    case OP_ORD:
    case OP_LENGTH:
    case OP_LEFT_SHIFT:
    case OP_RIGHT_SHIFT:
    case OP_NBIT_AND:
    case OP_NBIT_OR:
    case OP_NBIT_XOR:
    case OP_NCOMPLEMENT:
        return !(t & ~(type_t)NUMBER);
    default:
        return t && !(t & ~(type_t)(TRUE_ | FALSE_));
    }
}

static items
simply(pTHX_ rhei *r, state *s, op_t *o, const simple *rule)
{
    op_t *k = o->first;
    items *is;
    const char *what = rule->takes;
    /* with a comparison in it */
    type_t gives = (o->type == OP_INDEX || o->type == OP_RINDEX)
                           && o->private & OPpTRUEBOOL
                       ? BOOL_
                       : rule->gives;
    const items *first;
    /* |= and so on */
    const bool is_assign = o->flags & OPf_STACKED && k && k->flags & OPf_MOD;
    /* of strings, if all are */
    const bool by_kind = o->type == OP_BIT_AND || o->type == OP_BIT_OR
                         || o->type == OP_BIT_XOR || o->type == OP_COMPLEMENT;
    const bool from_undef =
        is_assign
        && (o->type == OP_BIT_OR || o->type == OP_BIT_XOR
            || o->type == OP_NBIT_OR || o->type == OP_NBIT_XOR
            || o->type == OP_SBIT_OR || o->type == OP_SBIT_XOR);
    bool is_held = FALSE; /* one of them as a number */
    is = each_of(aTHX_ r, s, k, NULL);
    first = is;
    if (s->dead)
        return NOTHING;
    for (; k; k = k->sibling, is++) {
        const list_t *l;
        const bool is_number = *what == 'n';
        type_t t;
        if (!is->first && (k->type == OP_NULL || k->type == OP_PUSHMARK))
            continue;
        l = read_list(aTHX_ r, s, *is);
        /* (sprintf may not use one) */
        t = of_list(aTHX_ r, s, l) | (l->always && *what != 'a' ? NONE : DUAL);
        if (is_held_as_number(k, t))
            is_held = TRUE;
        if (*what == 'a')
            all_converted(aTHX_ r, s, *is);
        if (*what == 'u') {
            if (t & UNDEFS)
                gives |= UNDEF;
            takes(k, o, t, WILD | (KNOWN & ~QR_), MAYBE_STRING);
        }
        else if (*what == 'a')
            takes(k, o, t, UNDEFS, MAYBE_STRING | MAYBE_NUMBER);
        else if (*what == 'm')
            all_converted(aTHX_ r, s, *is); /* undef means now */
        else if (*what)
            takes(k, o, t,
                  (is_number ? NOT_A_NUMBER & ~(type_t)(by_kind ? TEXTS : NONE)
                             : NOT_A_STRING)
                      & ~(type_t)(from_undef && is == first ? UNDEFS : NONE),
                  is_number ? MAYBE_NUMBER : MAYBE_STRING);
        if (is_number)
            converted(aTHX_ r, s, *is);
        if (*what && what[1] != '*')
            what++;
    }
    if (by_kind && is_held) {
        gives = INT;
        for (k = o->first; k; k = k->sibling)
            if (k->taker == o)
                k->bad |= TEXTS & NOT_A_NUMBER;
    }
    if (is_assign) {
        if (!first->last || first->last->kind != ONE
            || !first->last->e.cells) {
            no_rule(aTHX_ r, o);
            return NOTHING;
        }
        if (o->first->var >= 0 && r->vars[o->first->var].perls) {
            give_up(aTHX_ r, "a write to %s", r->vars[o->first->var].name);
            return NOTHING;
        }
        write_item(aTHX_ r, s, first->last, of_type(gives));
        return *first;
    }
    return result(aTHX_ r, s, o, of_type(gives));
}

/* ---- patterns */

/* The patterns that an op may match with: itself, or the qr that it has for
 * one, or any. */
static set_t
patterns_of(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *in, *k;
    value_t v = NOTHING_YET;
    int n = 0;
    for (in = o->first; in && in->type != OP_REGCOMP; in = in->sibling)
        NOOP;
    /* (an empty one is the last that matched) */
    if (!in)
        return just(aTHX_ r, o->pat->empty && o->type != OP_SPLIT
                                 ? WORLD
                                 : at_op(aTHX_ r, o, NAME, 0));
    for (k = in->first; k && k->first
                        && (k->type == OP_REGCRESET || k->type == OP_REGCMAYBE
                            || k->type == OP_NULL)
                        && !k->sibling && k->was != OP_RV2SV;
         k = k->first)
        NOOP;
    for (; k; k = k->sibling) {
        items is;
        if (k->type == OP_PUSHMARK)
            continue;
        is = op(aTHX_ r, s, k);
        if (s->dead || r->gave_up)
            return 0;
        v = taken(aTHX_ r, s, k, in, is, NOT_A_STRING, MAYBE_STRING);
        n++;
    }
    may_die(aTHX_ r, s);
    if (n == 1 && v.set && !(v.type & ~(type_t)REF_)) {
        set_t all = 0;
        U32 i;
        atom a;
        EACH (r, v.set, i, a) {
            const op_t *qr = from_qr(r, a);
            const leaf *l = leaf_at(r, s, a);
            if (!qr || !qr->pat->known || qr->pat->empty || !l)
                return just(aTHX_ r, WORLD);
            all =
                both(aTHX_ r, all, just(aTHX_ r, at_op(aTHX_ r, qr, NAME, 0)));
        }
        return all;
    }
    return just(aTHX_ r, WORLD);
}

static const pattern *
only_pattern(const rhei *r, set_t patterns)
{
    const atom a = r->sets[patterns].n == 1 ? r->sets[patterns].at[0] : WORLD;
    return a == WORLD || a == ABSENT
               ? NULL
               : (INT2PTR(const op_t *, r->atoms[a].a))->pat;
}

/* The module runs a pattern itself only if that ends soon and has no effect:
 * no group, no place of an earlier match, no property that the program may
 * make, two quantifiers at most. */
static bool
is_simple(REGEXP *rx)
{
    const char *c = RX_PRECOMP(rx), *end = c + RX_PRELEN(rx);
    int n = 0;
    for (; c < end; c++) {
        if (*c == '('
            || (*c == '\\' && c + 1 < end && isWORDCHAR_A(c[1])
                && !strchr("wWdDsSntr", c[1])))
            return FALSE;
        if (*c == '\\')
            c++;
        else if (strchr("*+?{", *c) && ++n > 2)
            return FALSE;
    }
    return TRUE;
}

/* What a substitution makes of texts that are known, where there was something
 * to replace. *rest: the value where there was nothing, without a text if
 * there always was. */
static value_t
substituted(pTHX_ rhei *r, op_t *o, value_t was, value_t with, value_t *rest)
{
    set_t texts, news, to = 0, left = 0;
    U32 i;
    atom a;
    value_t v = of_type(STR);
    if (!o->pat->rx || !is_simple(o->pat->rx)
        || !known_texts(aTHX_ r, was, &texts)
        || !known_texts(aTHX_ r, with, &news) || r->sets[news].n != 1
        || r->sets[o->made].n > 4 * MOST_TEXTS)
        return v;
    EACH (r, texts, i, a) {
        SV *text = r->atoms[a].text, *new = newSVpvs_flags("", SVs_TEMP);
        char *start = SvPV_nolen(text), *at = start, *end = SvEND(text);
        const SV *put = r->atoms[r->sets[news].at[0]].text;
        bool found = FALSE;
        if (SvUTF8(text) || SvUTF8(put))
            return v;
        while (pregexec(o->pat->rx, at, end, start, 0, text, 0)) {
            const SSize_t from = RX_OFFS_START(o->pat->rx, 0),
                          past = RX_OFFS_END(o->pat->rx, 0);
            if (past <= from || start + from < at)
                return v;
            sv_catpvn(new, at, start + from - at);
            sv_catsv(new, (SV *)put);
            at = start + past;
            found = TRUE;
            if (!o->pat->all || at >= end)
                break;
        }
        if (!found) {
            left = both(aTHX_ r, left, just(aTHX_ r, a));
            continue;
        }
        sv_catpvn(new, at, end - at);
        if (SvCUR(new) > 200)
            return v;
        to = both(aTHX_ r, to, just(aTHX_ r, atom_of_text(aTHX_ r, new)));
    }
    o->made = both(aTHX_ r, o->made, to);
    if (was.type & LISTED && !(was.type & (UNDEFS | BOOL_)))
        rest->set = left;
    if (!to)
        return v;
    v.type |= LISTED;
    v.set = to;
    return v;
}

/* A match or a substitution: s is where it matched, and *no where it did not.
 */
static void
try_pattern(pTHX_ rhei *r, state *s, op_t *o, state **no, items *won,
            items *lost)
{
    const int want = want_of(r, o);
    op_t *string = o->first, *by = NULL, *code = NULL, *k;
    const pattern *p;
    items is, to = NOTHING;
    set_t ids;
    value_t was, new = of_type(STR);
    pin pinned, pinned2;
    U32 i;
    atom a;
    *won = *lost = NOTHING;
    for (k = string->sibling; k; k = k->sibling) {
        if (k->type == OP_SUBSTCONT)
            code = k;
        else if (k->type != OP_REGCOMP)
            by = k;
    }
    is = op(aTHX_ r, s, string);
    HOLD(r, pinned, &is, 1);
    if (by && !s->dead && !r->gave_up)
        to = op(aTHX_ r, s, by);
    HOLD(r, pinned2, &to, 1);
    ids = s->dead || r->gave_up ? 0 : patterns_of(aTHX_ r, s, o);
    was = s->dead || r->gave_up
              ? NOTHING_YET
              : taken(aTHX_ r, s, string, o, is, NOT_A_STRING, MAYBE_STRING);
    if (o->type == OP_SUBST && !o->pat->keeps && is.last
        && is.last->kind
               == ONE) /* perl dies first if it may not write there */
        EACH (r, is.last->e.cells, i, a)
            if (a != ABSENT && r->atoms[a].fixed)
                string->has |= DUAL;
    *no = copy_state(aTHX_ r, s);
    if (s->dead || r->gave_up) {
        LET_GO(r, pinned2);
        LET_GO(r, pinned);
        return;
    }
    o->matched = both(aTHX_ r, o->matched, ids);
    {
        value_t v = NOTHING_YET;
        v.set = ids;
        tell_deed(aTHX_ r, HAS_MATCHED, o, v, NULL, 0, FALSE);
    }
    p = only_pattern(r, ids);
    /* so there was a string */
    if (p && p->known && p->fills && is.last && is.last->kind == ONE
        && was.type) {
        const bool is_number = p->is_number && o->type == OP_MATCH;
        value_t filled = limit(aTHX_ r, was,
                               is_number ? (NUMBER & ~FALSE_) | STR | DUAL
                                         : ~(type_t)(UNDEFS | FALSE_));
        if (is_number && filled.type & STR)
            filled.type |= CLEAN;
        bool of_match = FALSE; /* $1 =~ ... writes $1 */
        EACH (r, is.last->e.cells, i, a)
            if (r->atoms[a].how == BY_MATCH)
                of_match = TRUE;
        if (!filled.type)
            s->dead = TRUE;
        else if (!of_match && filled.type != was.type) {
            item one = *is.last;
            know(aTHX_ r, s, &one, filled);
        }
    }
    put_name(aTHX_ r, s, MATCHED, ids);
    r->matched_at = ++r->now;
    if (r->is_late)
        for (i = 0; i < r->sets[ids].n; i++)
            if (!r->atoms[r->sets[ids].at[i]].matches_late)
                r->atoms[r->sets[ids].at[i]].matches_late = r->late_grew =
                    news(r);
    for (i = 0; i < r->sets[ids].n; i++)
        written_now(aTHX_ r, r->sets[ids].at[i]);
    /* read after the match, if there was one */
    if (by) {
        taken(aTHX_ r, s, by, o, to, NOT_A_STRING, MAYBE_STRING);
        by->has |= DUAL;
    }
    if (by && !code && o->type == OP_SUBST) {
        value_t rest = was;
        new = substituted(aTHX_ r, o, was, scalar_of(aTHX_ r, s, to), &rest);
        if (!rest.set && was.set)
            (*no)->dead = TRUE;
        else if (rest.set != was.set && is.last && is.last->kind == ONE) {
            item one = *is.last;
            know(aTHX_ r, *no, &one, rest);
        }
    }
    LET_GO(r, pinned2);
    if (o->type == OP_MATCH) {
        if (want != G_LIST) {
            *won = value(aTHX_ r, TRUE_);
            *lost = value(aTHX_ r, FALSE_);
        }
        else if (!p || o->pat->all) {
            value_t each =
                of_type(!p     ? STR | UNDEF | (o->pat->all ? NONE : TRUE_)
                        : p->n ? NONE
                               : STR);
            for (i = 1; p && i <= p->n; i++)
                each = join(aTHX_ r, each, captured(aTHX_ r, s, i));
            *won = any_number(aTHX_ r, entry_of(each));
        }
        else {
            if (!p->n)
                *won = value(aTHX_ r, TRUE_);
            for (i = 1; i <= p->n; i++)
                append(won, one_value(aTHX_ r, captured(aTHX_ r, s, i)));
        }
        LET_GO(r, pinned);
        return;
    }
    if (code && !s->dead) {
        const type_t texts = STR | CLEAN | DUAL | TRUE_ | FALSE_;
        bool grew;
        if (!o->pat->keeps && was.type & ~(texts | LISTED) && is.last
            && is.last->kind == ONE && is.last->e.cells)
            /* perl makes it a string first */
            write_item(aTHX_ r, s, is.last,
                       with_type(aTHX_ r, limit(aTHX_ r, was, texts), STR));
        do {
            state *before = copy_state(aTHX_ r, s);
            const items to = op(aTHX_ r, s, code->first);
            if (!s->dead && !r->gave_up)
                taken(aTHX_ r, s, code->first, code, to, NOT_A_STRING,
                      MAYBE_STRING);
            if (!o->pat->all)
                break;
            grew = meet_again(aTHX_ r, &before, s);
            *s = *before;
        } while (grew && !r->gave_up);
        if (!s->dead)
            put_name(aTHX_ r, s, MATCHED, ids);
    }
    LET_GO(r, pinned);
    if (o->pat->keeps) {
        *won = one_value(aTHX_ r, new);
        /* the variable itself, and no copy */
        *lost = one_value(aTHX_ r, was);
        if (is.last && is.last->kind == ONE && is.last->e.cells) {
            lost->first->e.cells = is.last->e.cells;
            lost->first->e.fixed = TRUE;
        }
        return;
    }
    if (is.last && is.last->kind == ONE && is.last->e.cells)
        write_item(aTHX_ r, s, is.last, new);
    *won = value(aTHX_ r, INT);
    *lost = value(aTHX_ r, FALSE_);
}

static items
make_pattern(pTHX_ rhei *r, state *s, op_t *o)
{
    const atom a = at_op(aTHX_ r, o, CELL, 0);
    leaf *l;
    patterns_of(aTHX_ r, s, o);
    if (s->dead || r->gave_up)
        return NOTHING;
    make(aTHX_ r, s, a);
    l = new_leaf(aTHX_ r, s, a);
    l->v = of_type(STR);
    l->classes = of_text(aTHX_ r, newSVpvs_flags("Regexp", SVs_TEMP)).set;
    put(aTHX_ r, s, l);
    return one_value(aTHX_ r, refs_to(aTHX_ r, just(aTHX_ r, a)));
}

static items
transliterate(pTHX_ rhei *r, state *s, op_t *o)
{
    const items is = op(aTHX_ r, s, o->first);
    value_t v;
    if (s->dead || r->gave_up)
        return NOTHING;
    v = taken(aTHX_ r, s, o->first, o, is, NOT_A_STRING, MAYBE_STRING);
    /* an empty string stays as it is */
    v = of_type(STR | (v.type & (UNDEFS | FALSE_ | DUAL)));
    if (o->type == OP_TRANSR)
        return one_value(aTHX_ r, v);
    if (!(o->private & OPpTRANS_IDENTICAL) && is.last && is.last->kind == ONE
        && is.last->e.cells) {
        const members m = r->sets[is.last->e.cells];
        /* ($1 dies then, but not if it is empty) */
        if (m.n != 1 || r->atoms[m.at[0]].how != BY_MATCH)
            write_item(aTHX_ r, s, is.last, v);
    }
    return value(aTHX_ r, INT);
}

static items
split_string(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *string = o->first, *limit, *array = NULL;
    const set_t ids = patterns_of(aTHX_ r, s, o);
    const pattern *p = only_pattern(r, ids);
    value_t each = of_type(p ? STR : STR | UNDEF);
    items is, gives;
    set_t arrays;
    U32 i;
    if (s->dead || r->gave_up)
        return NOTHING;
    if (string && string->type == OP_REGCOMP)
        string = string->sibling;
    limit = string ? string->sibling : NULL;
    if (!limit) {
        no_rule(aTHX_ r, o);
        return NOTHING;
    }
    is = op(aTHX_ r, s, string);
    if (s->dead || r->gave_up)
        return NOTHING;
    taken(aTHX_ r, s, string, o, is, NOT_A_STRING, MAYBE_STRING);
    is = op(aTHX_ r, s, limit);
    if (s->dead || r->gave_up)
        return NOTHING;
    taken(aTHX_ r, s, limit, o, is, NOT_A_NUMBER, MAYBE_NUMBER);
    for (i = 1; p && i <= p->n; i++)
        if (!IS_SURE(p, i))
            each.type |= UNDEF;
    gives = any_number(aTHX_ r, entry_of(each));
    /* perl puts them into the array itself */
    if (o->private & OPpSPLIT_ASSIGN) {
        const int var = o->var;
        if (o->flags & OPf_STACKED)
            array = limit->sibling;
        if (var >= 0 && r->vars[var].perls) {
            give_up(aTHX_ r, "a write to %s", r->vars[var].name);
            return NOTHING;
        }
        if (var >= 0 && o->private & OPpLVAL_INTRO) {
            if (!(o->private & OPpSPLIT_LEX)) {
                give_up(aTHX_ r, "local %s with split", r->vars[var].name);
                return NOTHING;
            }
        }
        if (array) {
            is = holders(aTHX_ r, s, array);
            if (s->dead || r->gave_up)
                return NOTHING;
            arrays = is.first->e.cells;
        }
        else if (var >= 0)
            arrays = things_of(aTHX_ r, s, o);
        else {
            no_rule(aTHX_ r, o);
            return NOTHING;
        }
        clear_container(aTHX_ r, s, arrays);
        push_list(aTHX_ r, s, arrays, list_of(aTHX_ r, gives));
        if (want_of(r, o) == G_LIST)
            return elements_of(aTHX_ r, s, arrays);
    }
    return want_of(r, o) == G_LIST ? gives : value(aTHX_ r, INT);
}

/* A list in parentheses. In scalar context it is its last item, and those
 * before it are only run. */
static items
list_or_last(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *k = o->first;
    items *each;
    U32 n = 0;
    if (want_of(r, o) != G_SCALAR)
        return all_of(aTHX_ r, s, k);
    each = each_of(aTHX_ r, s, k, NULL);
    if (!k || s->dead)
        return NOTHING;
    for (; k->sibling; k = k->sibling) {
        /* a list that a function takes */
        if (k->type != OP_PUSHMARK && !(k->type == OP_NULL && !k->first)
            && want_of(r, k) != G_VOID)
            break;
        n++;
    }
    if (!k->sibling)
        return each[n];
    {
        items all = NOTHING;
        for (k = o->first; k; k = k->sibling)
            append(&all, *each++);
        return all;
    }
}

static items
rule(pTHX_ rhei *r, state *s, op_t *o)
{
    items is;
    value_t v;
    type_t t;
    op_t *k = o->first;
    const simple *known = simple_rule(o->type);
    if (known)
        return simply(aTHX_ r, s, o, known);
    switch (o->type) {
    case OP_PUSHMARK:
    case OP_ENTER:
    case OP_UNSTACK:
    case OP_NEXTSTATE:
    case OP_DBSTATE:
        return NOTHING;
    case OP_STUB:
        return want_of(r, o) == G_SCALAR ? value(aTHX_ r, UNDEF) : NOTHING;
    case OP_FLOP: { /* a .. b in a list */
        op_t *ends =
            k && k->type == OP_FLIP && k->first && k->first->type == OP_RANGE
                ? k->first
                : NULL;
        if (!ends || want_of(r, o) != G_LIST)
            break;
        is = all_of(aTHX_ r, s, ends->first);
        if (s->dead)
            return NOTHING;
        all_converted(aTHX_ r, s, is);
        t = of_list(aTHX_ r, s, read_list(aTHX_ r, s, is));
        may_die(aTHX_ r, s);
        return any_number(
            aTHX_ r,
            entry_of(of_type(t & ~(WHOLE | FLOAT) ? INT | STR : INT)));
    }
    case OP_NULL:
        if (loop_test(o))
            return modifier(aTHX_ r, s, loop_test(o), o->body_first);
        switch (o->was) {
        case OP_CONST:
        case OP_PUSHMARK:
        case OP_NEXTSTATE:
        case OP_DBSTATE:
        case OP_STUB:
            if (k)
                break;
            return NOTHING;
        case OP_SCOPE:
        case OP_LINESEQ:
            return statements(aTHX_ r, s, k);
        case OP_ARGCHECK: /* a signature. Its statements are no block of their
                             own */
            if (!k || k->type != OP_LINESEQ)
                break;
            return statements(aTHX_ r, s, k->first);
        case OP_LEAVE:
            return block_of(aTHX_ r, s, k, TRUE);
        case OP_AASSIGN:
            return in_place(aTHX_ r, s, o);
        case OP_LIST:
            return list_or_last(aTHX_ r, s, o);
        case OP_NULL:
            /* $x = <$fh> */
            if (k && k->sibling
                && (k->sibling->type == OP_READLINE
                    || k->sibling->type == OP_GLOB)
                && k->sibling->flags & OPf_STACKED) {
                is = op(aTHX_ r, s, k->sibling);
                return s->dead || r->gave_up ? NOTHING
                                             : assign_to(aTHX_ r, s, k, is);
            }
            /* FALLTHROUGH */
        case OP_NOT: /* a test may be turned round in place of its `not` */
            return all_of(aTHX_ r, s, k);
        default:
            break;
        }
        break;
    case OP_LIST:
        return list_or_last(aTHX_ r, s, o);
    case OP_MATCH:
    case OP_SUBST: {
        state *no;
        items won, lost;
        try_pattern(aTHX_ r, s, o, &no, &won, &lost);
        return ways_meet(aTHX_ r, s, no, won, lost);
    }
    case OP_QR:
        return make_pattern(aTHX_ r, s, o);
    case OP_TRANS:
    case OP_TRANSR:
        return transliterate(aTHX_ r, s, o);
    case OP_SPLIT:
        return split_string(aTHX_ r, s, o);
    case OP_POS:
        if (!k || o->private & OPpLVAL_INTRO || o->flags & OPf_MOD)
            break;
        op(aTHX_ r, s, k);
        return s->dead ? NOTHING : value(aTHX_ r, INT | UNDEF);
    case OP_LEAVE:
    case OP_SCOPE:
    case OP_LINESEQ:
        return block_of(aTHX_ r, s, k,
                        o->type == OP_SCOPE ? NO_SCOPE
                        : o->type == OP_LEAVE && o->flags & OPf_SPECIAL
                            ? SCOPE_OF_NAMES
                            : SCOPE);
    case OP_LEAVELOOP:
        return loop(aTHX_ r, s, o);
    case OP_LEAVETRY:
        return eval_block(aTHX_ r, s, o, NULL);
    case OP_PUSHDEFER:
        /* (a `finally` block is one too) */
        if (!k)
            break;
        open_undo(aTHX_ r, s)->block = k;
        return anything(aTHX_ r);
    case OP_LAST:
    case OP_NEXT:
    case OP_REDO:
    case OP_RETURN:
        return jump(aTHX_ r, s, o);
    case OP_DIE:
        is = all_of(aTHX_ r, s, k);
        if (!s->dead && is.first) { /* $@ has it then */
            const entry e = list_any(aTHX_ r, read_list(aTHX_ r, s, is));
            write_cells(aTHX_ r, s, just(aTHX_ r, WORLD), e.v);
            throw(aTHX_ r, e.v);
        }
        may_die(aTHX_ r, s);
        s->dead = TRUE;
        return NOTHING;
    case OP_EXIT: /* no eval catches it, and the defer blocks of each caller
                     run */
        if (r->defers) {
            give_up(aTHX_ r, "exit in a program with a defer block");
            return NOTHING;
        }
        is = all_of(aTHX_ r, s, k);
        if (k && !s->dead) {
            taken(aTHX_ r, s, k, o, is, NOT_A_NUMBER, MAYBE_NUMBER);
            may_die(aTHX_ r, s);
        }
        s->dead = TRUE;
        return NOTHING;

    case OP_CONST:
        if (o->is_ref) {
            const atom cell = make(aTHX_ r, s, at_op(aTHX_ r, o, CELL, 0));
            put_value(aTHX_ r, s, cell,
                      o->constant.type == UNDEF ? of_type(UNSET)
                                                : o->constant);
            r->atoms[cell].fixed = TRUE;
            return one_value(aTHX_ r, refs_to(aTHX_ r, just(aTHX_ r, cell)));
        }
        if (o->is_list && !(o->constant.type & REFS)) {
            const atom list = make(aTHX_ r, s, at_op(aTHX_ r, o, ARRAY, 0));
            U32 i;
            for (i = 0; i < o->count && i <= MOST_AT; i++)
                push_value(aTHX_ r, s, list,
                           i < MOST_LIST && o->each[i].type ? o->each[i]
                                                            : o->constant,
                           TRUE);
            {
                const set_t made = cells_in(aTHX_ r, s, list);
                atom a;
                EACH (r, made, i, a)
                    r->atoms[a].fixed = TRUE;
            }
            return one_value(aTHX_ r, refs_to(aTHX_ r, just(aTHX_ r, list)));
        }
        if (o->data)
            return one_value(aTHX_ r,
                             value_before(aTHX_ r, o->data, "a constant"));
        if (o->constant.type & REFS) {
            give_up(aTHX_ r, "a constant that is a reference");
            return NOTHING;
        }
        return one_value(aTHX_ r, o->constant.type == UNDEF ? of_type(UNSET)
                                                            : o->constant);
    case OP_UNDEF:
        if (o->var >= 0)
            return result(aTHX_ r, s, o, of_type(UNSET));
        if (!k)
            return value(aTHX_ r, UNSET);
        if (is_holder(k)) {
            is = holders(aTHX_ r, s, k);
            if (!s->dead && !r->gave_up)
                clear_container(aTHX_ r, s, is.first->e.cells);
        }
        else if (is_target(k)) {
            is = target_of(aTHX_ r, s, k);
            if (!s->dead && !r->gave_up)
                write_item(aTHX_ r, s, is.last, of_type(UNSET));
            /* undef of a `my` gives the variable */
            if (k->type == OP_PADSV)
                return s->dead ? NOTHING : is;
        }
        else if (k->type == OP_RV2GV) {
            const set_t globs = globs_at(aTHX_ r, s, k);
            if (!s->dead && !r->gave_up)
                empty_globs(aTHX_ r, s, k, globs, FALSE);
        }
        else
            break;
        return value(aTHX_ r, UNSET);
    case OP_EMPTYAVHV:
    case OP_ANONLIST:
    case OP_ANONHASH: {
        const bool hash =
            o->type == OP_ANONHASH
            || (o->type == OP_EMPTYAVHV && o->private & OPpEMPTYAVHV_IS_HV);
        const atom new = at_op(aTHX_ r, o, hash ? HASH : ARRAY, 0);
        pin p;
        is = settle(aTHX_ r, s, all_of(aTHX_ r, s, k));
        if (s->dead)
            return NOTHING;
        HOLD(r, p, &is, 1);
        r->atoms[new].taken = TRUE;
        make(aTHX_ r, s, new);
        if (hash) {
            const list_t *l = read_list(aTHX_ r, s, is);
            if (l->parity == 2)
                o->says = "Odd number of elements in anonymous hash";
            else
                o->fine = TRUE;
            put_pairs(aTHX_ r, s, just(aTHX_ r, new), &is);
        }
        else
            push_list(aTHX_ r, s, just(aTHX_ r, new),
                      read_list(aTHX_ r, s, is));
        LET_GO(r, p);
        v = ref_to(aTHX_ r, new);
        if (o->type != OP_EMPTYAVHV || !(o->private & OPpTARGET_MY))
            return one_value(aTHX_ r, v);
        if (o->private & OPpLVAL_INTRO)
            open_my(aTHX_ r, s, o, o->var);
        is = cells_at(aTHX_ r, lead(aTHX_ r, s, o->var), r->vars[o->var].key,
                      just(aTHX_ r, r->vars[o->var].key));
        write_item(aTHX_ r, s, is.first, v);
        return is;
    }
    case OP_ANONCODE: {
        const sub_t *sub = find_sub(r, (CV *)o->callee);
        if (!sub) {
            give_up(aTHX_ r, "a sub that is not there");
            return NOTHING;
        }
        return one_value(
            aTHX_ r,
            made_here(aTHX_ r, s, at_op(aTHX_ r, o, CODE, sub->index), FALSE));
    }
    case OP_RUNCV: /* __SUB__ */
        if (o->private & OPpOFFBYONE)
            break;
        if (r->here->tree->type == OP_LEAVE)
            return value(aTHX_ r, UNDEF);
        return one_value(
            aTHX_ r, made_here(aTHX_ r, s, code_of(aTHX_ r, r->here), TRUE));
    case OP_INTROCV:
        return NOTHING;
    case OP_CLONECV: {
        const atom name = r->vars[o->var].key;
        const sub_t *sub = own_sub(aTHX_ r, &r->vars[o->var], NULL);
        if (!sub)
            return NOTHING;
        v = made_here(aTHX_ r, s, at_op(aTHX_ r, o, CODE, sub->index), FALSE);
        /* (a sub that is still about has the older one) */
        put_name(aTHX_ r, s, name, both(aTHX_ r, name_now(r, s, name), v.set));
        return NOTHING;
    }
    case OP_RV2CV:
        k = code_kid(o);
        if (!k)
            break;
        is = code_at(aTHX_ r, s, k);
        if (s->dead || r->gave_up)
            return NOTHING;
        if (k->type == OP_GV || k->type == OP_PADCV)
            return is;
        {
            const set_t codes = followed(aTHX_ r, s, o, k, is,
                                         scalar_of(aTHX_ r, s, is), CODE);
            v = refs_to(aTHX_ r, codes);
            return s->dead
                       ? NOTHING
                       : one_value(aTHX_ r, has_atom(r, codes, ABSENT)
                                                ? with_type(aTHX_ r, v, WILD)
                                                : v);
        }
    case OP_SREFGEN:
    case OP_REFGEN:
        is = make_refs(aTHX_ r, s, o);
        return s->dead || want_of(r, o) == G_LIST
                   ? is
                   : one_value(aTHX_ r, scalar_of(aTHX_ r, s, is));
    case OP_MULTIPARAM:
        signature(aTHX_ r, s, o);
        return NOTHING;
    case OP_PARAMTEST:
        default_value(aTHX_ r, s, o);
        return NOTHING;
    case OP_REQUIRE:
    case OP_DOFILE:
        return read_file(aTHX_ r, s, o, k);
    case OP_ONCE: { /* a state variable gets its value */
        const atom flag = at_op(aTHX_ r, o, CELL, 0);
        const type_t was = content(aTHX_ r, s, flag).type;
        state *skip;
        items ran = NOTHING, skipped = NOTHING;
        while (k && k->type == OP_NULL && !k->first)
            k = k->sibling;
        if (!k || !k->sibling)
            break;
        skip = was & TRUE_ ? copy_state(aTHX_ r, s) : dead_state(aTHX_ r);
        if (!(was & FALSE_))
            s->dead = TRUE;
        else {
            put_value(aTHX_ r, s, flag,
                      of_type(TRUE_ | (r->atoms[flag].many ? FALSE_ : NONE)));
            ran = op(aTHX_ r, s, k);
        }
        skipped = op(aTHX_ r, skip, k->sibling);
        return ways_meet(aTHX_ r, s, skip, ran, skipped);
    }

    case OP_PADSV:
    case OP_RV2SV:
        return variable(aTHX_ r, s, o);
    case OP_PADAV:
    case OP_PADHV:
    case OP_RV2AV:
    case OP_RV2HV:
        return whole(aTHX_ r, s, o);
    case OP_AELEM:
    case OP_HELEM:
        return elem(aTHX_ r, s, o);
    case OP_ASLICE:
    case OP_HSLICE:
        return slice(aTHX_ r, s, o, FALSE);
    case OP_KVASLICE:
    case OP_KVHSLICE:
        return slice(aTHX_ r, s, o, TRUE);
    case OP_AV2ARYLEN:
        if (!k || !is_holder(k))
            break;
        is = holders(aTHX_ r, s, k);
        if (s->dead || r->gave_up)
            return NOTHING;
        /* something may write to it */
        if (o->flags & OPf_MOD) {
            const set_t arrays = is.first->e.cells;
            set_t cells = 0;
            atom a;
            U32 i;
            EACH (r, arrays, i, a) {
                const atom cell =
                    a == WORLD ? WORLD
                               : make(aTHX_ r, s,
                                      atom_by(aTHX_ r, BY_LAST, CELL, a, 0));
                if (a == ABSENT)
                    continue;
                if (a != WORLD)
                    put_value(aTHX_ r, s, cell, of_type(INT));
                cells = both(aTHX_ r, cells, just(aTHX_ r, cell));
            }
            return cells_at(aTHX_ r, cells, 0, 0);
        }
        return value(aTHX_ r, INT);
    case OP_SASSIGN:
        if (!k || !k->sibling || o->private & OPpASSIGN_BACKWARDS)
            break;
        is = op(aTHX_ r, s, k);
        if (s->dead)
            return NOTHING;
        if (k->sibling->type == OP_AV2ARYLEN || k->sibling->type == OP_SUBSTR)
            return assign_part(aTHX_ r, s, k, k->sibling, is);
        return assign_to(aTHX_ r, s, k->sibling, is);
    case OP_SUBSTR:
        return part_of_string(aTHX_ r, s, o);
    case OP_LSLICE:
        return list_slice(aTHX_ r, s, o);
    case OP_AASSIGN:
        return list_assign(aTHX_ r, s, o, NULL, NULL);
    case OP_AND:
    case OP_OR:
    case OP_DOR:
    case OP_ANDASSIGN:
    case OP_ORASSIGN:
    case OP_DORASSIGN:
        return logic(aTHX_ r, s, o);
    case OP_COND_EXPR:
        return choose(aTHX_ r, s, o);
    case OP_NOT:
        is = op(aTHX_ r, s, k);
        if (s->dead)
            return NOTHING;
        v = scalar_of(aTHX_ r, s, is);
        return value(
            aTHX_ r,
            (that_is(aTHX_ r, v, FALSE, FALSE).type ? TRUE_ : NONE)
                | (that_is(aTHX_ r, v, TRUE, FALSE).type ? FALSE_ : NONE));
    case OP_DEFINED:
        if (k && k->type == OP_RV2CV)
            return value(aTHX_ r, is_there(aTHX_ r, s, o, k));
        if (!k || is_holder(k))
            break;
        is = op(aTHX_ r, s, k);
        if (s->dead)
            return NOTHING;
        v = scalar_of(aTHX_ r, s, is);
        return value(aTHX_ r, (v.type & UNDEFS ? FALSE_ : NONE)
                                  | (v.type & ~UNDEFS ? TRUE_ : NONE));
    case OP_REF: {
        static const struct {
            type_t type;
            const char *name;
        } NAMES[] = {
            {AREF, "ARRAY"}, {HREF, "HASH"}, {CREF, "CODE"}, {GREF, "GLOB"}};
        unsigned i;
        is = k ? op(aTHX_ r, s, k) : variable(aTHX_ r, s, o);
        if (s->dead)
            return NOTHING;
        v = scalar_of(aTHX_ r, s, is);
        t = look(r, s, v);
        {
            const value_t names = class_names(aTHX_ r, s, v);
            v = of_type(t & ~(WILD | KNOWN) ? FALSE_ : NONE);
            for (i = 0; i < C_ARRAY_LENGTH(NAMES); i++)
                if (t & NAMES[i].type)
                    v = join(aTHX_ r, v,
                             of_text(aTHX_ r,
                                     sv_2mortal(newSVpv(NAMES[i].name, 0))));
            if (t & (WILD | SREF))
                v = with_type(aTHX_ r, v, STR);
            if (names.type)
                v = join(aTHX_ r, v, names);
        }
        return result(aTHX_ r, s, o, v);
    }
    case OP_BLESSED:
    case OP_REFTYPE:
    case OP_REFADDR: {
        value_t gives;
        is = op(aTHX_ r, s, k);
        if (s->dead)
            return NOTHING;
        v = scalar_of(aTHX_ r, s, is);
        t = look(r, s, v);
        gives = o->type == OP_BLESSED ? class_names(aTHX_ r, s, v)
                                      : of_type(!(t & (WILD | KNOWN))   ? NONE
                                                : o->type == OP_REFTYPE ? STR
                                                                        : INT);
        if (t & ~(type_t)KNOWN || (o->type == OP_BLESSED && t & PLAIN))
            gives = with_type(aTHX_ r, gives, UNDEF);
        return result(aTHX_ r, s, o, gives);
    }
    case OP_ISA: {
        const sub_t *sub;
        for (sub = r->subs; sub; sub = sub->next)
            if (strEQ(SvPV_nolen(sub->name), "isa")) {
                give_up(aTHX_ r,
                        "isa, where a class has an isa method of its own");
                return NOTHING;
            }
        all_of(aTHX_ r, s, k);
        return s->dead ? NOTHING : value(aTHX_ r, BOOL_);
    }
    case OP_BLESS:
        return bless_rule(aTHX_ r, s, o);
    case OP_METHSTART:
        return method_starts(aTHX_ r, s, o);
    case OP_INITFIELD:
        field_starts(aTHX_ r, s, o);
        return NOTHING;
    case OP_HELEMEXISTSOR:
        return param_or(aTHX_ r, s, o);
    case OP_SCALAR:
        /* (a mark is left before the text of a here-document) */
        if (k && k->sibling && !k->first
            && (k->type == OP_PUSHMARK || k->type == OP_NULL))
            k = k->sibling;
        is = op(aTHX_ r, s, k);
        if (s->dead)
            return NOTHING;
        return is.first && is.first == is.last && is.first->kind == ONE
                   ? is
                   : one_value(aTHX_ r, scalar_of(aTHX_ r, s, is));
    case OP_WANTARRAY:
        if (r->here->any_want)
            return value(aTHX_ r, TRUE_ | FALSE_ | UNDEF);
        return value(aTHX_ r, r->want == G_LIST     ? TRUE_
                              : r->want == G_SCALAR ? FALSE_
                                                    : UNDEF);
    case OP_ENTERSUB:
        return call(aTHX_ r, s, o);

    case OP_PUSH:
    case OP_UNSHIFT:
        return push_or_unshift(aTHX_ r, s, o);
    case OP_SHIFT:
    case OP_POP:
        return shift_or_pop(aTHX_ r, s, o);
    case OP_SPLICE:
        return splice_rule(aTHX_ r, s, o);
    case OP_KEYS:
    case OP_VALUES:
    case OP_EACH:
    case OP_AKEYS:
    case OP_AVALUES:
    case OP_AEACH:
        return keys_of(aTHX_ r, s, o);
    case OP_DELETE:
        return delete_part(aTHX_ r, s, o);
    case OP_EXISTS: {
        state *no;
        items if_yes, if_no;
        if (k && k->type == OP_RV2CV)
            return value(aTHX_ r, is_there(aTHX_ r, s, o, k));
        if (!k || (k->was != OP_HELEM && k->was != OP_AELEM))
            break;
        if (match_holder(r, k->first)) {
            elem(aTHX_ r, s, k);
            return s->dead ? NOTHING : value(aTHX_ r, BOOL_);
        }
        test(aTHX_ r, s, o, FALSE, &no, &if_yes, &if_no);
        return ways_meet(aTHX_ r, s, no, if_yes, if_no);
    }
    case OP_GREPWHILE:
    case OP_MAPWHILE:
    case OP_ANYWHILE:
        return map_or_grep(aTHX_ r, s, o);
    case OP_SORT:
        return sort_list(aTHX_ r, s, o);
    case OP_REVERSE: {
        list_t *l, *to;
        U32 i;
        is = all_of(aTHX_ r, s, k);
        if (s->dead)
            return NOTHING;
        if (want_of(r, o) != G_LIST)
            return result(aTHX_ r, s, o, of_type(STR));
        l = list_of(aTHX_ r, is);
        if (!l->n && !l->more)
            return NOTHING;
        if (l->more || l->n != l->always)
            return any_number(aTHX_ r, list_any(aTHX_ r, l));
        to = new_list(aTHX_ r);
        *to = *l;
        for (i = 0; i < l->n; i++)
            to->at[i] = l->at[l->n - 1 - i];
        return a_list(aTHX_ r, to);
    }
    case OP_JOIN:
        if (k && k->type == OP_PUSHMARK)
            k = k->sibling;
        {
            items *each = each_of(aTHX_ r, s, k, NULL);
            if (s->dead)
                return NOTHING;
            for (; k; k = k->sibling, each++) {
                const list_t *l = read_list(aTHX_ r, s, *each);
                takes(k, o, of_list(aTHX_ r, s, l) | MAYBE_NONE(l),
                      NOT_A_STRING, MAYBE_STRING);
            }
        }
        return result(aTHX_ r, s, o, of_type(STR));
    case OP_REPEAT: {
        items *each;
        if (!k || !k->sibling
            || (o->flags & OPf_STACKED && k->flags & OPf_MOD))
            break;
        each = each_of(aTHX_ r, s, k, NULL);
        if (s->dead)
            return NOTHING;
        v = taken(aTHX_ r, s, k->sibling, o, each[1], NOT_A_NUMBER,
                  MAYBE_NUMBER);
        converted(aTHX_ r, s, each[1]);
        if (o->private & OPpREPEAT_DOLIST && want_of(r, o) == G_LIST) {
            /* the same variables each time, and no copies */
            const list_t *l = list_of(aTHX_ r, each[0]);
            set_t texts;
            if (known_texts(aTHX_ r, v, &texts) && r->sets[texts].n == 1) {
                const IV n =
                    SvIV(sv_mortalcopy(r->atoms[r->sets[texts].at[0]].text));
                if (n <= 0 || (!l->n && !l->more))
                    return NOTHING;
                if (n <= MOST_LIST && n * (IV)l->n <= MOST_LIST) {
                    list_t *all = new_list(aTHX_ r);
                    IV i;
                    for (i = 0; i < n; i++)
                        list_append(aTHX_ r, all, l);
                    return all->n || all->more ? a_list(aTHX_ r, all)
                                               : NOTHING;
                }
            }
            return any_number(aTHX_ r, list_any(aTHX_ r, l));
        }
        taken(aTHX_ r, s, k, o, each[0], NOT_A_STRING, MAYBE_STRING);
        return result(aTHX_ r, s, o, of_type(STR));
    }
    case OP_SCHOMP:
    case OP_SCHOP:
    case OP_CHOMP:
    case OP_CHOP:
        while (k && k->type == OP_NULL && k->was == OP_LIST)
            k = k->first;
        if (k && k->type == OP_PUSHMARK)
            k = k->sibling;
        for (; k; k = k->sibling) {
            const bool is_chomp = o->type == OP_SCHOMP || o->type == OP_CHOMP;
            set_t in;
            atom h;
            U32 i;
            const bool is_set =
                k->type == OP_SASSIGN
                || (k->type == OP_NULL && k->first && k->first->sibling)
                || (k->private & OPpTARGET_MY
                    && PL_opargs[k->type] & OA_TARGLEX
                    && k->var >= 0); /* chomp(my $x = <$fh>) */
            if (k->type == OP_AASSIGN) {
                const list_t *l;
                is = op(aTHX_ r, s, k);
                if (s->dead || r->gave_up)
                    return NOTHING;
                l = list_of(aTHX_ r, is);
                takes(k, o,
                      of_list(aTHX_ r, s, read_list(aTHX_ r, s, is)) | DUAL,
                      NOT_A_STRING, MAYBE_STRING);
                for (i = 0; i < l->n + 2; i++) {
                    const entry *e = i < l->n ? &l->at[i] : &l->rest[i - l->n];
                    if (e->cells)
                        write_cells(aTHX_ r, s, e->cells,
                                    with_type(aTHX_ r,
                                              contents(aTHX_ r, s, e->cells),
                                              STR));
                }
                continue;
            }
            if (is_target(k) || is_set) {
                is = is_set ? op(aTHX_ r, s, k) : target_of(aTHX_ r, s, k);
                if (s->dead || r->gave_up)
                    return NOTHING;
                if (!is.last || !is.last->e.cells) {
                    no_rule(aTHX_ r, o);
                    return NOTHING;
                }
                v = taken(aTHX_ r, s, k, o, is, NOT_A_STRING, MAYBE_STRING);
                write_item(aTHX_ r, s, is.last,
                           of_type((v.type
                                    & ~(LISTED | (is_chomp ? NONE : CLEAN)
                                        | (is_chomp ? NONE
                                                    : REFS | (NUMBER & ~FALSE_)
                                                          | WORD)))
                                   | STR));
                if (is_chomp && v.type & REF_)
                    write_item(aTHX_ r, s, is.last,
                               with_type(aTHX_ r, v, STR));
                continue;
            }
            if (!is_holder(k)) {
                no_rule(aTHX_ r, o);
                return NOTHING;
            }
            is = holders(aTHX_ r, s, k);
            if (s->dead || r->gave_up)
                return NOTHING;
            in = is.first->e.cells;
            v = NOTHING_YET;
            EACH (r, in, i, h)
                if (h != ABSENT) {
                    /* (so a write adds) */
                    const set_t cells = both(aTHX_ r, cells_in(aTHX_ r, s, h),
                                             just(aTHX_ r, WORLD));
                    v = join(aTHX_ r, v,
                             contents(aTHX_ r, s, cells_in(aTHX_ r, s, h)));
                    write_cells(aTHX_ r, s, cells, of_type(STR));
                }
            takes(k, o, look(r, s, v) | DUAL, NOT_A_STRING, MAYBE_STRING);
        }
        return result(
            aTHX_ r, s, o,
            of_type(o->type == OP_SCHOMP || o->type == OP_CHOMP ? INT : STR));

    case OP_ADD:
    case OP_SUBTRACT:
    case OP_MULTIPLY:
    case OP_DIVIDE:
    case OP_MODULO:
    case OP_POW:
    case OP_I_ADD:
    case OP_I_SUBTRACT:
    case OP_I_MULTIPLY:
    case OP_I_DIVIDE:
    case OP_I_MODULO:
    case OP_LT:
    case OP_GT:
    case OP_LE:
    case OP_GE:
    case OP_EQ:
    case OP_NE:
    case OP_NCMP:
    case OP_I_LT:
    case OP_I_GT:
    case OP_I_LE:
    case OP_I_GE:
    case OP_I_EQ:
    case OP_I_NE:
    case OP_I_NCMP:
        return binary(aTHX_ r, s, o, FALSE);
    case OP_CONCAT:
    case OP_SLT:
    case OP_SGT:
    case OP_SLE:
    case OP_SGE:
    case OP_SEQ:
    case OP_SNE:
    case OP_SCMP:
        return binary(aTHX_ r, s, o, TRUE);
    case OP_PREINC:
    case OP_I_PREINC:
        return step(aTHX_ r, s, o, TRUE, FALSE);
    case OP_PREDEC:
    case OP_I_PREDEC:
        return step(aTHX_ r, s, o, FALSE, FALSE);
    case OP_POSTINC:
    case OP_I_POSTINC:
        return step(aTHX_ r, s, o, TRUE, TRUE);
    case OP_POSTDEC:
    case OP_I_POSTDEC:
        return step(aTHX_ r, s, o, FALSE, TRUE);
    case OP_NEGATE:
    case OP_I_NEGATE:
        is = op(aTHX_ r, s, k);
        if (s->dead)
            return NOTHING;
        v = taken(aTHX_ r, s, k, o, is, NOT_A_NUMBER & ~WORD, MAYBE_NUMBER);
        t = step_of(v.type & ~(LISTED | CLEAN), FALSE, TRUE);
        if (o->type == OP_I_NEGATE && t & FLOAT)
            t = (t & ~FLOAT) | INT;
        return result(aTHX_ r, s, o, of_type(t));
    case OP_STRINGIFY:
        while (k && k->type == OP_NULL && !k->first)
            k = k->sibling;
        if (!k || k->sibling)
            break;
        is = op(aTHX_ r, s, k);
        if (s->dead)
            return NOTHING;
        v = longer_text(
            aTHX_ r, o,
            taken(aTHX_ r, s, k, o, is, NOT_A_STRING, MAYBE_STRING),
            of_text(aTHX_ r, newSVpvs_flags("", SVs_TEMP)));
        return result(aTHX_ r, s, o, v);
    case OP_MULTICONCAT:
        return join_strings(aTHX_ r, s, o);
    case OP_PRINT:
    case OP_SAY:
    case OP_PRTF:
    case OP_WARN:
        return print(aTHX_ r, s, o);
    case OP_OPEN:
    case OP_SYSOPEN:
    case OP_OPEN_DIR:
    case OP_CLOSE:
    case OP_EOF:
    case OP_CLOSEDIR:
    case OP_BINMODE:
    case OP_SEEK:
    case OP_SYSSEEK:
    case OP_TRUNCATE:
    case OP_FLOCK:
    case OP_REWINDDIR:
    case OP_SEEKDIR:
    case OP_FILENO:
    case OP_TELL:
    case OP_TELLDIR:
    case OP_GETC:
    case OP_SYSWRITE:
    case OP_READ:
    case OP_SYSREAD:
    case OP_READDIR:
    case OP_SELECT:
    case OP_STAT:
    case OP_LSTAT:
    case OP_GLOB:
    case OP_BACKTICK:
    case OP_FTRREAD:
    case OP_FTRWRITE:
    case OP_FTREXEC:
    case OP_FTEREAD:
    case OP_FTEWRITE:
    case OP_FTEEXEC:
    case OP_FTIS:
    case OP_FTSIZE:
    case OP_FTMTIME:
    case OP_FTATIME:
    case OP_FTCTIME:
    case OP_FTROWNED:
    case OP_FTEOWNED:
    case OP_FTZERO:
    case OP_FTSOCK:
    case OP_FTCHR:
    case OP_FTBLK:
    case OP_FTFILE:
    case OP_FTDIR:
    case OP_FTPIPE:
    case OP_FTSUID:
    case OP_FTSGID:
    case OP_FTSVTX:
    case OP_FTLINK:
    case OP_FTTTY:
    case OP_FTTEXT:
    case OP_FTBINARY:
        return file_rule(aTHX_ r, s, o);
    case OP_READLINE:
        return read_line(aTHX_ r, s, o);
    case OP_LEAVETRYCATCH:
        return try_block(aTHX_ r, s, o);
    case OP_XOR:
        all_of(aTHX_ r, s, k);
        return s->dead ? NOTHING : value(aTHX_ r, BOOL_);
    case OP_RV2GV: /* *STDOUT */
    {
        const set_t globs = globs_at(aTHX_ r, s, o);
        if (s->dead || r->gave_up)
            return NOTHING;
        v = glob_value(aTHX_ r, globs);
        if (o->private & OPpLVAL_INTRO)
            empty_globs(aTHX_ r, s, o, globs, TRUE);
        return one_value(aTHX_ r, v);
    }
    case OP_GELEM:
        return part_of_glob(aTHX_ r, s, o);
    case OP_WEAKEN:
        if (!k)
            break;
        is = op(aTHX_ r, s, k);
        if (s->dead || r->gave_up)
            return NOTHING;
        v = taken(aTHX_ r, s, k, o, is, 0, 0);
        if (is.last && is.last->kind == ONE && is.last->e.cells) {
            U32 i;
            atom a;
            /* it may become undef at any time */
            EACH (r, is.last->e.cells, i, a)
                if (a != ABSENT && !r->atoms[a].weak)
                    r->atoms[a].weak = r->shared_grew = news(r);
            write_item(aTHX_ r, s, is.last, with_type(aTHX_ r, v, UNDEF));
        }
        return NOTHING;
    case OP_UNWEAKEN:
        op(aTHX_ r, s, k);
        return NOTHING;
    case OP_LOCALTIME:
    case OP_GMTIME: {
        items all = NOTHING;
        int i;
        is = op(aTHX_ r, s, k);
        if (s->dead)
            return NOTHING;
        if (k)
            taken(aTHX_ r, s, k, o, is, NOT_A_NUMBER, MAYBE_NUMBER);
        /* (the year may be too large) */
        if (want_of(r, o) != G_LIST)
            return result(aTHX_ r, s, o, of_type(k ? STR | UNDEF : STR));
        if (k)
            return any_number(aTHX_ r, entry_of(of_type(INT)));
        for (i = 0; i < 9; i++)
            append(&all, value(aTHX_ r, INT));
        return all;
    }
    case OP_UNPACK:
    case OP_CALLER:
    case OP_TMS:
        /* it gives the arguments too */
        if (o->type == OP_CALLER && o->stash == gv_stashpvs("DB", 0))
            break;
        for (; k; k = k->sibling) {
            is = op(aTHX_ r, s, k);
            if (s->dead)
                return NOTHING;
            if (is.first)
                taken(aTHX_ r, s, k, o, is,
                      o->type == OP_CALLER ? NOT_A_NUMBER : NOT_A_STRING,
                      o->type == OP_CALLER ? MAYBE_NUMBER : MAYBE_STRING);
        }
        t = o->type == OP_CALLER && o->first
                ? ANY
                : STR | (o->type == OP_CALLER ? UNDEF : NONE);
        return want_of(r, o) == G_LIST
                   ? any_number(aTHX_ r, entry_of(of_type(t)))
                   : result(aTHX_ r, s, o, of_type(STR | UNDEF));
    default:
        break;
    }
    no_rule(aTHX_ r, o);
    return NOTHING;
}

/* Ops that only pass control or a value on. Any other may die, which matters
 * in an eval. */
static bool
is_safe(OPCODE type)
{
    switch (type) {
    case OP_NULL:
    case OP_LIST:
    case OP_PUSHMARK:
    case OP_ENTER:
    case OP_UNSTACK:
    case OP_STUB:
    case OP_NEXTSTATE:
    case OP_DBSTATE:
    case OP_LEAVE:
    case OP_SCOPE:
    case OP_LINESEQ:
    case OP_LEAVELOOP:
    case OP_LEAVETRY:
    case OP_PUSHDEFER:
    case OP_LAST:
    case OP_NEXT:
    case OP_REDO:
    case OP_RETURN:
    case OP_DIE:
    case OP_EXIT:
    case OP_CONST:
    case OP_EMPTYAVHV:
    case OP_ANONCODE:
    case OP_PADAV:
    case OP_PADHV:
    case OP_PADSV:
    case OP_SASSIGN:
    case OP_AND:
    case OP_OR:
    case OP_DOR:
    case OP_ANDASSIGN:
    case OP_ORASSIGN:
    case OP_DORASSIGN:
    case OP_COND_EXPR:
    case OP_NOT:
    case OP_SCALAR:
    case OP_DEFINED:
    case OP_WANTARRAY:
    case OP_METHSTART:
    case OP_INITFIELD:
    case OP_HELEMEXISTSOR:
    case OP_ENTERSUB: /* (it says so itself, unless it only marks a place) */
        return TRUE;
    default:
        return FALSE;
    }
}

/* What an op gives that cannot be read, where all the causes are wanted:
 * anything. The ops in it may have more causes. */
static items
unread(pTHX_ rhei *r, state *s, op_t *o)
{
    /* (the last op in it finds the sub) */
    const bool is_call = o->type == OP_ENTERSUB;
    op_t *k = o->first;
    if (is_call && k && !k->sibling)
        k = k->first;
    for (; k && !s->dead; k = k->sibling)
        if (k->first && k->type != OP_RV2GV && (k->sibling || !is_call))
            op(aTHX_ r, s, k);
    if (s->dead)
        return NOTHING;
    if (o->flags & OPf_MOD)
        return cells_at(aTHX_ r, just(aTHX_ r, WORLD), 0, 0);
    return want_of(r, o) == G_LIST ? anything(aTHX_ r) : value(aTHX_ r, ANY);
}

/* The rule for an op where all the causes are wanted. One that cannot be read
 * says so once. */
static items
try_rule(pTHX_ rhei *r, state *s, op_t *o)
{
    const state was = *s;
    op_t *const caller = r->caller;
    const op_t *const written = r->written;
    frame *const f = r->frame;
    pin *const pins = r->pins;
    U8 *const enters = r->enters;
    run *const writer = r->writer;
    const bool share = r->share, widen = r->widen;
    const int want = r->want, catching = r->catching, leaving = r->leaving,
              depth = r->depth;
    /* what it leaves is not there */
    if (r->in_pieces
        && (o->type == OP_NEXT || o->type == OP_LAST || o->type == OP_REDO
            || o->type == OP_RETURN)) {
        (void)unread(aTHX_ r, s, o);
        s->dead = TRUE;
        return NOTHING;
    }
    /* a part of what is a cause */
    if (o->type == OP_ENTERITER || o->type == OP_ITER || o->type == OP_FLOP
        || o->type == OP_RANGE)
        return unread(aTHX_ r, s, o);
    if (!o->is_unread) {
        const items is = rule(aTHX_ r, s, o);
        if (!keep_cause(aTHX_ r))
            return is;
        o->is_unread = TRUE;
    }
    *s = was;
    r->caller = caller;
    r->written = written;
    r->frame = f;
    r->pins = pins;
    r->enters = enters;
    r->writer = writer;
    r->share = share;
    r->widen = widen;
    r->want = want;
    r->catching = catching;
    r->leaving = leaving;
    r->depth = depth;
    return unread(aTHX_ r, s, o);
}

/* ---- require and do FILE */

/* What perl did when it compiled a file comes to the state. is_first: a place
 * that still has what it had before now has that. */
static void
bring(pTHX_ rhei *r, state *s, const node *before, const node *after,
      bool is_first)
{
    const leaf *was, *now, *to;
    if (!after || before == after)
        return;
    if (after->bit) {
        bring(aTHX_ r, s, before, after->kid[0], is_first);
        bring(aTHX_ r, s, before, after->kid[1], is_first);
        return;
    }
    was = find(before, after->key);
    to = (const leaf *)after;
    if (!was
        || (meet_leaves(aTHX_ r, was, to) == was
            && meet_leaves(aTHX_ r, to, was) == to))
        return;
    now = leaf_at(r, s, after->key);
    if (now
        && !(is_first && !r->atoms[after->key].many
             && meet_leaves(aTHX_ r, now, was) == now
             && meet_leaves(aTHX_ r, was, now) == was))
        to = meet_leaves(aTHX_ r, now, to);
    put(aTHX_ r, s, to);
    /* one glob with two names */
    if (r->atoms[after->key].how == BY_VAR
        && r->vars[r->atoms[after->key].a].twin)
        put_name(aTHX_ r, s, after->key, to->v.set);
    if (r->atoms[after->key].kind == NAME
        && r->atoms[after->key].how == BY_VAR)
        renamed(aTHX_ r, s, (int)r->atoms[after->key].a);
}

static bool
sees_file(const rhei *r, const sub_t *of)
{
    const sub_t *sub;
    int i, k;
    for (sub = r->subs; sub; sub = sub->next)
        for (i = 0; i < sub->nsees; i++)
            for (k = 0; k < of->nowns; k++)
                if (sub->sees[i] == of->owns[k])
                    return TRUE;
    return FALSE;
}

/* Does a place have what it had then, and nothing else? */
static bool
is_same(pTHX_ rhei *r, atom a, const leaf *now, const leaf *was)
{
    U32 i;
    /* perl made it when it compiled that file, or no code had it until then */
    if (!was) {
        was = find(r->start, a);
        if (now == was)
            return TRUE;
    }
    if (!now || !was)
        return now && !r->atoms[a].written;
    if (meet_leaves(aTHX_ r, now, was) != now
        || meet_leaves(aTHX_ r, was, now) != was)
        return FALSE;
    if (!r->atoms[a].written)
        return TRUE;
    if (now->shape) {
        for (i = 0; i < now->shape->n; i++)
            if (r->sets[now->shape->at[i].cells].n != 1)
                return FALSE;
        return !now->shape->rest;
    }
    /* another number, say */
    if (r->atoms[a].kind == CELL && !(now->v.type & (KNOWN | LISTED))
        && now->v.type & ~UNDEFS)
        return FALSE;
    return r->atoms[a].kind == CELL && now->v.type && !(now->v.type & ~UNDEFS)
               ? TRUE
               : r->sets[now->v.set].n == 1;
}

/* All that this name leads to is as perl had it before it compiled the file.
 */
static bool
is_as_before(pTHX_ rhei *r, const state *s, const file *f, atom name)
{
    const set_t now = name_now(r, s, name);
    const bool grew = r->grew;
    bool same =
        !now
        || is_same(aTHX_ r, name, leaf_at(r, s, name), find(f->before, name));
    U32 i;
    atom a;
    const set_t all = same ? reached(aTHX_ r, s, now) : 0;
    if (same)
        EACH (r, all, i, a)
            if (a != ABSENT
                && !is_same(aTHX_ r, a, leaf_at(r, s, a), find(f->before, a)))
                same = FALSE;
    r->grew = grew;
    return same;
}

static bool
is_loaded_now(pTHX_ rhei *r, const state *s, const file *f)
{
    return f->want
               ? content(aTHX_ r, s, at_op(aTHX_ r, (op_t *)&f->flag, CELL, 0))
                         .type
                     == TRUE_
               : content(aTHX_ r, s,
                         at_op(aTHX_ r, &f->first->loaded, CELL, 0))
                         .type
                     == TRUE_;
}

/* The BEGIN blocks of a file ran when it was compiled for the check, on what
 * perl had then. What they used must be the same where the program reads the
 * file. */
static bool
is_as_compiled(pTHX_ rhei *r, const state *s, const file *f)
{
    HE *he;
    const file *other;
    int i;
    if (!f->touched)
        return TRUE;
    hv_iterinit(f->touched);
    while ((he = hv_iternext(f->touched))) {
        const char *key = HePV(he, PL_na);
        const void *at;
        Copy(key + 1, &at, sizeof(at), char);
        if (*key == 'f') {
            const sub_t *sub = (const sub_t *)at;
            for (i = 0; i < sub->nsees; i++)
                if (!is_as_before(aTHX_ r, s, f, r->vars[sub->sees[i]].key)) {
                    give_up(aTHX_ r,
                            "%s, whose BEGIN blocks use %s, which the program "
                            "may have changed",
                            SvPV_nolen(f->name), r->vars[sub->sees[i]].name);
                    return FALSE;
                }
        }
        else {
            GV *gv = (GV *)at;
            SV **known = var_at(aTHX_ r, gv, *key, FALSE);
            const int var = known && SvIOK(*known) ? (int)SvIVX(*known) : -1;
            if (var < 0 || !r->vars[var].reached) {
                for (other = r->files; other && other != f;
                     other = other->next)
                    if (other->touched
                        && hv_exists(other->touched, key, HeKLEN(he))
                        && HeVAL(he) == &PL_sv_yes
                        && !is_loaded_now(aTHX_ r, s, other)) {
                        give_up(aTHX_ r,
                                "%s, whose BEGIN blocks use %c%s, as those of "
                                "%s do",
                                SvPV_nolen(f->name), *key, GvNAME(gv),
                                SvPV_nolen(other->name));
                        return FALSE;
                    }
            }
            else if (*key != '&'
                     && !is_as_before(aTHX_ r, s, f, r->vars[var].key)) {
                give_up(aTHX_ r,
                        "%s, whose BEGIN blocks use %s, which the program may "
                        "have changed",
                        SvPV_nolen(f->name), r->vars[var].name);
                return FALSE;
            }
        }
    }
    /* what the BEGIN blocks of another file made, and only code of this one
     * reads */
    for (i = 0; i < r->nvars; i++) {
        const struct {
            IV var;
            const file *f;
        } use = {i, f};
        const char sigil = r->vars[i].name[0];
        const GV *gv = r->vars[i].gv;
        char key[1 + sizeof(gv)];
        if (!gv || sigil == '&' || !r->uses
            || !hv_exists(r->uses, (const char *)&use, sizeof(use)))
            continue;
        key[0] = sigil;
        Copy(&gv, key + 1, sizeof(gv), char);
        for (other = r->files; other; other = other->next)
            if (other != f && other->touched
                && hv_exists(other->touched, key, sizeof(key))
                && !find(other->before, r->vars[i].key)
                && !is_loaded_now(aTHX_ r, s, other)) {
                give_up(aTHX_ r,
                        "%s, which uses %s as the BEGIN blocks of %s left it",
                        SvPV_nolen(f->name), r->vars[i].name,
                        SvPV_nolen(other->name));
                return FALSE;
            }
    }
    return TRUE;
}

/* What compiling the file left. */
static void
bring_all(pTHX_ rhei *r, state *s, const file *f)
{
    const bool grew = r->grew;
    const file *other;
    r->brings = TRUE;
    for (other = r->files; other && other != f; other = other->next)
        bring(aTHX_ r, s, other->before, other->after, FALSE);
    bring(aTHX_ r, s, f->before, f->after, TRUE);
    r->brings = FALSE;
    r->grew = grew;
}

static items
run_file(pTHX_ rhei *r, state *s, op_t *o, file *f, int want)
{
    if (f->how == IS_USED)
        return anything(aTHX_ r);
    /* (another cause was in its way) */
    if (f->how != IS_LOST && !f->sub) {
        give_up(aTHX_ r, "a file that is read when the program runs");
        return NOTHING;
    }
    if (f->how == IS_LOST) {
        if (!is_as_compiled(aTHX_ r, s, f))
            return NOTHING;
        write_cells(aTHX_ r, s, just(aTHX_ r, WORLD), of_type(STR));
        may_die(aTHX_ r, s);
        s->dead = TRUE;
        return NOTHING;
    }
    return call_sub(aTHX_ r, s, code_of(aTHX_ r, f->sub), NULL, o, want);
}

/* What @INC or %INC leads to, or 0 if no code of the program has it. */
static set_t
inc_now(pTHX_ const rhei *r, const state *s, char sigil)
{
    int i;
    for (i = 0; i < r->nvars; i++)
        if (r->vars[i].gv == PL_incgv && r->vars[i].name[0] == sigil
            && r->vars[i].reached)
            return name_now(r, s, r->vars[i].key);
    return 0;
}

/* @INC has what it had when perl looked for the file. */
static bool
inc_is(pTHX_ rhei *r, const state *s, AV *paths)
{
    const set_t now = inc_now(aTHX_ r, s, '@');
    U32 i, k;
    atom a;
    EACH (r, now, i, a) {
        const shape *h = a == WORLD ? NULL : parts(r, s, a);
        if (!h || h->rest || h->n != av_count(paths))
            return FALSE;
        for (k = 0; k < h->n; k++) {
            const value_t v = has_atom(r, h->at[k].cells, ABSENT)
                                  ? NOTHING_YET
                                  : contents(aTHX_ r, s, h->at[k].cells);
            if (!(v.type & LISTED) || v.type & ~(TEXTS | LISTED)
                || r->sets[v.set].n != 1
                || !sv_eq(r->atoms[r->sets[v.set].at[0]].text,
                          *av_fetch(paths, k, 1)))
                return FALSE;
        }
    }
    return TRUE;
}

/* What %INC says of that file: TRUE_, FALSE_ or UNDEF, or some of them. */
static type_t
is_loaded(pTHX_ rhei *r, const state *s, const file *f, SV *name)
{
    const set_t in = inc_now(aTHX_ r, s, '%');
    type_t is = NONE;
    U32 i;
    atom h;
    if (!in)
        return f ? content(aTHX_ r, s,
                           at_op(aTHX_ r, &f->first->loaded, CELL, 0))
                       .type
                 : TRUE_;
    EACH (r, in, i, h) {
        const set_t cells =
            cells_of_part(aTHX_ r, s, h, atom_of_text(aTHX_ r, name));
        const type_t t =
            contents(aTHX_ r, s, without(aTHX_ r, cells, ABSENT)).type;
        if (has_atom(r, cells, ABSENT))
            is |= FALSE_;
        if (t & UNDEFS)
            is |= UNDEF;
        if (t & ~UNDEFS)
            is |= TRUE_;
    }
    return is;
}

static void
now_loaded(pTHX_ rhei *r, state *s, const file *f, type_t is)
{
    const set_t in = inc_now(aTHX_ r, s, '%');
    const atom part = atom_of_text(aTHX_ r, f->name);
    U32 i;
    atom h;
    put_value(aTHX_ r, s, at_op(aTHX_ r, &f->first->loaded, CELL, 0),
              of_type(is));
    EACH (r, in, i, h) {
        const bool sure = r->sets[in].n == 1 && !r->atoms[h].many;
        set_t cells;
        if (is & ~FALSE_) {
            value_t v = of_type((is & TRUE_ ? STR : NONE) | (is & UNDEF));
            if (sure) { /* perl puts a new one there */
                cells = just(aTHX_ r,
                             make(aTHX_ r, s,
                                  atom_by(aTHX_ r, BY_PART, CELL, h, part)));
                put_part(aTHX_ r, s, h, part, cells);
            }
            else
                cells = vivify_part(aTHX_ r, s, h, part, FALSE);
            write_cells(aTHX_ r, s, cells, v);
        }
        cells = is == FALSE_ && sure ? just(aTHX_ r, ABSENT)
                                     : cells_of_part(aTHX_ r, s, h, part);
        if (is & FALSE_)
            put_part(aTHX_ r, s, h, part, maybe_not(aTHX_ r, cells));
    }
}

static items
read_one(pTHX_ rhei *r, state *s, op_t *o, SV *name)
{
    const bool is_do = o->type == OP_DOFILE;
    const int want = is_do ? want_of(r, o) : 0;
    file *f = file_of(aTHX_ r, name, want == G_VOID ? G_SCALAR : want, NULL);
    atom flag;
    type_t was;
    int i;
    state *other;
    items is;
    if (!f) {
        if (!is_do && looks_like_number(name))
            return value(aTHX_ r, TRUE_);
        if (!is_do
            && (text_is(aTHX_ name, "Carp.pm")
                || hv_exists_ent(r->had, name, 0))
            && is_loaded(aTHX_ r, s, NULL, name) == TRUE_)
            return value(aTHX_ r, text_is(aTHX_ name, "Carp.pm")
                                      ? TRUE_ | INT
                                      : TRUE_);
        if (!is_do && text_is(aTHX_ name, "Carp.pm") && !r->names_inc)
            return value(aTHX_ r, TRUE_ | INT);
        if (r->wanted)
            av_push(r->wanted, newSVpvf("%c%" SVf,
                                        !is_do           ? 'r'
                                        : want == G_LIST ? 'l'
                                                         : 's',
                                        SVfARG(name)));
        give_up(aTHX_ r, "a file that is read when the program runs");
        return NOTHING;
    }
    if (!inc_is(aTHX_ r, s, f->paths) && *SvPV_nolen(name) != '/'
        && strnNE(SvPV_nolen(name), "./", 2)
        && strnNE(SvPV_nolen(name), "../", 3)) {
        give_up(aTHX_ r, "a file that is read when the program runs, which "
                         "@INC may change");
        return NOTHING;
    }
    if (f->in_package && o->stash != f->package) {
        give_up(aTHX_ r, "%s, which uses the package that reads it",
                SvPV_nolen(name));
        return NOTHING;
    }
    if (r->changes_dir)
        for (i = 0; i <= (int)av_count(f->paths); i++) {
            const char *path = i ? SvPV_nolen(*av_fetch(f->paths, i - 1, 1))
                                 : SvPV_nolen(name);
            if (i ? *path != '/' && *SvPV_nolen(name) != '/' : *path == '.') {
                give_up(aTHX_ r, "%s, which depends on the directory",
                        SvPV_nolen(name));
                return NOTHING;
            }
        }
    if (is_do && f->how == IS_LOST && r->writes_files) {
        give_up(aTHX_ r, "%s, which is not there yet", SvPV_nolen(name));
        return NOTHING;
    }
    flag = at_op(aTHX_ r, &f->flag, CELL, 0);
    if (is_do) {
        if (!is_as_compiled(aTHX_ r, s, f))
            return NOTHING;
        bring_all(aTHX_ r, s, f);
        now_loaded(aTHX_ r, s, f,
                   f->how == IS_LOST ? TRUE_ | FALSE_ | UNDEF : TRUE_);
        if (f->how == IS_LOST)
            return want == G_LIST
                       ? any_number(aTHX_ r, entry_of(of_type(UNDEF)))
                       : value(aTHX_ r, UNDEF);
        if (content(aTHX_ r, s, flag).type & TRUE_ && f->sub
            && sees_file(r, f->sub)) {
            give_up(aTHX_ r, "%s, which makes its subs again",
                    SvPV_nolen(name));
            return NOTHING;
        }
        put_value(aTHX_ r, s, flag, of_type(TRUE_));
        return eval_block(aTHX_ r, s, o, f);
    }
    was = is_loaded(aTHX_ r, s, f, name);
    if (was & UNDEF)
        may_die(aTHX_ r, s);
    if (content(aTHX_ r, s, flag).type & TRUE_ && was & FALSE_ && f->sub
        && sees_file(r, f->sub)) {
        give_up(aTHX_ r, "%s, which makes its subs again", SvPV_nolen(name));
        return NOTHING;
    }
    other = was & TRUE_ ? copy_state(aTHX_ r, s) : dead_state(aTHX_ r);
    if (!other->dead)
        put_value(aTHX_ r, other, at_op(aTHX_ r, &f->first->loaded, CELL, 0),
                  of_type(TRUE_));
    is = NOTHING;
    if (!(was & FALSE_))
        s->dead = TRUE;
    else {
        frame in;
        value_t v;
        if (!is_as_compiled(aTHX_ r, s, f))
            return NOTHING;
        put_value(aTHX_ r, s, flag, of_type(TRUE_));
        bring_all(aTHX_ r, s, f);
        now_loaded(aTHX_ r, s, f, f->how == IS_LOST ? FALSE_ | UNDEF : TRUE_);
        Zero(&in, 1, frame);
        in.kind = EVAL;
        in.up = r->frame;
        in.depth = DEPTH(s);
        r->frame = &in;
        is = run_file(aTHX_ r, s, o, f, G_SCALAR);
        r->frame = in.up;
        if (in.dies) {
            if (f->how != IS_LOST)
                now_loaded(aTHX_ r, in.dies, f, UNDEF);
            may_die(aTHX_ r, in.dies);
        }
        if (f->how == IS_READ && f->sub->is_true && !s->dead)
            is = value(aTHX_ r, TRUE_);
        else if (!s->dead) {
            state no = *s;
            v = scalar_of(aTHX_ r, s, is);
            now_loaded(aTHX_ r, &no, f, FALSE_);
            may_die(aTHX_ r, &no);
            v = limit(aTHX_ r, v, IF_TRUE);

            if (!v.type)
                s->dead = TRUE;
            is = one_value(aTHX_ r, v);
        }
    }
    return ways_meet(aTHX_ r, s, other, is, value(aTHX_ r, TRUE_));
}

static items
read_file(pTHX_ rhei *r, state *s, op_t *o, op_t *k)
{
    value_t v;
    state now;
    items gives = NOTHING;
    bool some = FALSE;
    U32 i;
    set_t names;
    if (!k) {
        no_rule(aTHX_ r, o);
        return NOTHING;
    }
    v = scalar_of(aTHX_ r, s, op(aTHX_ r, s, k));
    if (s->dead || r->gave_up)
        return NOTHING;
    if (v.type & UNDEFS)
        may_die(aTHX_ r, s);
    v.type &= ~UNDEFS;
    /* a version */
    if (k->type == OP_CONST && r->sets[k->constant.set].n != 1)
        return value(aTHX_ r, TRUE_);
    if (v.type & ~(TEXTS | LISTED) || (v.type && !(v.type & LISTED))) {
        give_up(aTHX_ r, "a file that is read when the program runs");
        return NOTHING;
    }
    now = *s;
    names = v.set;
    s->dead = TRUE;
    for (i = 0; i < r->sets[names].n && !r->gave_up; i++) {
        const atom a = r->sets[names].at[i];
        state its = now;
        items is;
        if (r->atoms[a].kind != TEXT)
            continue;
        is = read_one(aTHX_ r, &its, o, r->atoms[a].text);
        if (some)
            gives = ways_meet(aTHX_ r, s, &its, gives, is);
        else {
            *s = its;
            gives = is;
        }
        some = TRUE;
    }
    return s->dead ? NOTHING : gives;
}

static items
op(pTHX_ rhei *r, state *s, op_t *o)
{
    items is = NOTHING;
    /* (one that follows a reference says itself where it dies) */
    const bool is_plain =
        o
        && (o->type == OP_RV2SV || o->type == OP_RV2AV || o->type == OP_RV2HV);
    const int part = r->apart ? PART_OF_LIMITS : 1;
    const char *const at = (const char *)&is;
    if ((size_t)(at < r->stack_at ? r->stack_at - at : at - r->stack_at)
        > r->stack_room)
        too_much(aTHX_ r, "it is nested too deeply");
    if ((r->scratch && r->scratch->all > r->had_scratch + MOST_SCRATCH / part)
        || (r->memory && r->memory->all > r->had_memory + MOST_SCRATCH / part))
        too_much(aTHX_ r, "it takes too much memory to read");
    if (r->work > r->had_work + MOST_WORK / part)
        too_much(aTHX_ r, "it takes too long to read");
    if (r->gave_up)
        s->dead = TRUE;
    if (s->dead || !o)
        return is;
    o->came = r->apart;
    if (o->line) {
        r->line = o->line;
        r->file = o->file;
    }
    if (r->may_end || (!is_plain && !is_safe(o->type)))
        may_die(aTHX_ r, s);
    is = r->causes ? try_rule(aTHX_ r, s, o) : rule(aTHX_ r, s, o);
    if (r->gave_up)
        s->dead = TRUE;
    if (s->dead)
        return NOTHING;
    if (r->may_end || (!is_plain && !is_safe(o->type)))
        may_die(aTHX_ r, s);
    return is;
}

/* ---- the whole program */

/* Which subs are called by name, and which calls are asked about. */
static void
look_through(pTHX_ rhei *r, state *s, sub_t *sub, op_t *o, bool maybe)
{
    op_t *k;
    bool may_not = FALSE;
    o->in = sub;
    if (maybe && o->var >= 0 && o->private & OPpLVAL_INTRO)
        r->vars[o->var].stays = TRUE;
    if (o->type == OP_ONCE) {
        const atom flag = at_op(aTHX_ r, o, CELL, 0);
        if (r->atoms[flag].many != o->in_many) {
            r->atoms[flag].many = o->in_many;
            r->many_turn++;
        }
        make(aTHX_ r, s, flag);
        put_value(aTHX_ r, s, flag,
                  of_type(sub->cv && CvPADLIST(sub->cv) && !CvCLONE(sub->cv)
                                  && !SvPADSTALE(PadARRAY(PadlistARRAY(
                                      CvPADLIST(sub->cv))[1])[o->targ])
                              ? TRUE_
                              : FALSE_));
    }
    if (o->type == OP_PUSHDEFER)
        r->defers = TRUE;
    if (o->type == OP_SELECT || o->type == OP_CLOSE
        || (o->type == OP_RV2GV && o->private & OPpLVAL_INTRO))
        r->turns = TRUE;
    if (o->type == OP_OPEN || o->type == OP_SYSOPEN)
        for (k = o->first; k; k = k->sibling)
            if (k->type == OP_GV && k->callee) {
                if (!r->opens)
                    r->opens = (HV *)sv_2mortal((SV *)newHV());
                hv_store(r->opens, (const char *)&k->callee, sizeof(k->callee),
                         newSV(0), 0);
            }
    if (o->type == OP_DEFINED && (k = o->first) && k->type == OP_RV2CV
        && (k = code_kid(k)) && k->type == OP_GV && k->callee) {
        const GV *gv = isGV_with_GP(k->callee) ? (GV *)k->callee
                                               : CvGV((CV *)k->callee);
        if (!r->asks_for)
            r->asks_for = (HV *)sv_2mortal((SV *)newHV());
        (void)hv_store(r->asks_for, (const char *)&gv, sizeof(gv),
                       newSV(0), 0);
    }
    if ((o->type == OP_GV || o->type == OP_SORT) && o->callee) {
        CV *cv =
            isGV_with_GP(o->callee) ? GvCV((GV *)o->callee) : (CV *)o->callee;
        sub_t *named = find_sub(r, cv);
        if (named && named != sub)
            named->is_named = TRUE;
    }
    /* any method of that name may be meant */
    if (o->method) {
        sub_t *named;
        for (named = r->subs; named; named = named->next)
            if (named != sub
                && sv_eq(named->name, o->method))
                named->is_named = TRUE;
    }
    if (o->type == OP_ENTERSUB) {
        op_t *last = o->first;
        if (last && last->type == OP_NULL && last->was == OP_LIST)
            last = last->first;
        while (last && last->sibling)
            last = last->sibling;
        if (last && last->first && last->first->type == OP_GV
            && last->first->callee) {
            SV *what = last->first->callee;
            GV *gv = isGV_with_GP(what) ? (GV *)what : CvGV((CV *)what);
            SSize_t i;
            for (i = 0; i <= av_top_index(r->asked); i++)
                if (strEQ(GvNAME(gv), SvPV_nolen(*av_fetch(r->asked, i, 0))))
                    o->asked = TRUE;
        }
    }
    switch (o->type) {
    case OP_AND:
    case OP_OR:
    case OP_DOR:
    case OP_COND_EXPR:
    case OP_ANDASSIGN:
    case OP_ORASSIGN:
    case OP_DORASSIGN:
    case OP_ONCE:
        may_not = TRUE;
    }
    for (k = o->first; k; k = k->sibling)
        if (IS_STATEMENT(k)
            || (k->type == OP_NULL
                && (k->was == OP_NEXTSTATE || k->was == OP_DBSTATE)))
            maybe = FALSE;
    for (k = o->first; k; k = k->sibling)
        look_through(aTHX_ r, s, sub, k, maybe || (may_not && k != o->first));
}

/* ---- what is in memory when the program starts: perl has run the BEGIN
 * blocks and the modules by then */

#define MOST_DATA 20000 /* so many things are read */
#define MOST_KEPT 256   /* and so many keys of one hash are kept apart */

/* Is there magic that runs code when it is read or written? */
static bool
is_tied(const SV *sv)
{
    return SvTYPE(sv) >= SVt_PVMG && SvMAGICAL(sv)
           && (mg_find(sv, PERL_MAGIC_tiedscalar)
               || mg_find(sv, PERL_MAGIC_tied)
               || mg_find(sv, PERL_MAGIC_tiedelem));
}

/* Or that gives it a value of its own? */
static bool
is_odd(const SV *sv)
{
    const MAGIC *mg;
    if (SvTYPE(sv) < SVt_PVMG || !SvMAGICAL(sv))
        return FALSE;
    for (mg = SvMAGIC(sv); mg; mg = mg->mg_moremagic)
        if (!strchr("<~gwIiEe@]VHl", mg->mg_type)
            && !(mg->mg_type == PERL_MAGIC_regdata))
            return TRUE;
    return FALSE;
}

static bool
has_value(const SV *sv)
{
    return SvTYPE(sv) == SVt_PVAV   ? AvFILLp((const AV *)sv) >= 0
           : SvTYPE(sv) == SVt_PVHV ? cBOOL(HvTOTALKEYS((const HV *)sv))
                                    : SvTYPE(sv) >= SVt_PVCV || SvOK(sv);
}

/* The program can reach this. */
static void
reach(pTHX_ rhei *r, SV *sv)
{
    if (!sv || sv == &PL_sv_undef || r->gave_up
        || hv_exists(r->data_at, (const char *)&sv, sizeof(sv)))
        return;
    if (r->ndata == MOST_DATA) {
        if (!r->causes) {
            too_much(aTHX_ r,
                     "too much data that was there before the program ran");
            return;
        }
        give_up(aTHX_ r,
                "too much data that was there before the program ran");
        (void)keep_cause(aTHX_ r);
    }
    if (r->ndata == r->cap_data) {
        r->cap_data = r->cap_data ? r->cap_data * 2 : 256;
        Renew(r->data, r->cap_data, SV *);
    }
    r->data[r->ndata++] = sv;
    (void)hv_store(r->data_at, (const char *)&sv, sizeof(sv), newSVuv(0), 0);
}

static void
reach_class(pTHX_ rhei *r, HV *stash)
{
    const struct xpvhv_aux *aux = HvAUX(stash);
    U32 i;
    reach(aTHX_ r, (SV *)aux->xhv_class_initfields_cv);
    for (i = 0; aux->xhv_class_adjust_blocks
                && i < av_count(aux->xhv_class_adjust_blocks);
         i++)
        reach(aTHX_ r, AvARRAY(aux->xhv_class_adjust_blocks)[i]);
}

/* The subs of that name in all packages. */
static void
reach_named(pTHX_ rhei *r, HV *stash, SV *name, int depth)
{
    STRLEN i;
    bool stub;
    if (depth > 20 || !HvARRAY(stash))
        return;
    reach(aTHX_ r, (SV *)sub_in(aTHX_ stash, name, &stub));
    for (i = 0; i <= HvMAX(stash); i++) {
        const HE *he;
        for (he = HvARRAY(stash)[i]; he; he = HeNEXT(he)) {
            const STRLEN len = HeKLEN(he);
            HV *in;
            if (len < 2 || strNE(HeKEY(he) + len - 2, "::")
                || !isGV_with_GP(HeVAL(he)))
                continue;
            in = GvHV((GV *)HeVAL(he));
            if (in && in != stash && in != PL_defstash)
                reach_named(aTHX_ r, in, name, depth + 1);
        }
    }
}

static void
reach_method(pTHX_ rhei *r, SV *name)
{
    const char *colon = last_in(aTHX_ name, "::");
    if (colon)
        name = newSVpvn_flags(colon + 2, SvEND(name) - colon - 2,
                              SVs_TEMP | SvUTF8(name));
    if (hv_exists_ent(r->methods, name, 0))
        return;
    (void)hv_store_ent(r->methods, name, newSViv(1), 0);
    reach_named(aTHX_ r, PL_defstash, name, 0);
}

/* A sub that is written in C, or that has a rule: something leads to it. */
static sub_t *
sub_in_c(pTHX_ rhei *r, const CV *cv, bool is_new)
{
    SV **known =
        cv ? hv_fetch(r->in_c, (const char *)&cv, sizeof(cv), is_new) : NULL;
    sub_t *sub;
    if (known && SvOK(*known))
        return INT2PTR(sub_t *, SvUVX(*known));
    if (!known || !is_new || !CvGV(cv)
        || !(CvISXSUB(cv) || c_sub_of(aTHX_ cv, NULL)))
        return NULL;
    sub = TAKE(&r->memory, 1, sub_t);
    sub->is_c = sub->is_module = sub->reached = TRUE;
    sub->cv = cv;
    sub->stash = GvSTASH(CvGV(cv));
    sub->name = keep_text(aTHX_ r, newSVpv(GvNAME(CvGV(cv)), 0));
    sub->full = keep_text(aTHX_ r, newSV(0));
    gv_efullname4(sub->full, CvGV(cv), NULL, TRUE);
    sub->tree = TAKE(&r->memory, 1, op_t);
    sub->tree->type = OP_LEAVESUB;
    sub->tree->var = -1;
    av_push(r->keep, SvREFCNT_inc_simple_NN((SV *)cv));
    add_sub(r, sub);
    sv_setuv(*known, PTR2UV(sub));
    return sub;
}

static void
reach_var(pTHX_ rhei *r, int var)
{
    var_t *v = &r->vars[var];
    if (v->reached)
        return;
    v->reached = TRUE;
    /* of a module, or from builtin::export_lexically */
    if (!v->gv && v->name[0] == '&' && v->outer)
        reach(aTHX_ r, (SV *)(v->is_state ? state_sub(aTHX_ v)
                                          : PadnamePROTOCV(v->pad)));
    if (!v->gv)
        return;
    if (v->name[0] == '&') {
        CV *cv = GvCVGEN(v->gv) ? NULL : GvCV(v->gv);
        if (cv && !sub_in_c(aTHX_ r, cv, TRUE) && CvROOT(cv))
            reach(aTHX_ r, (SV *)cv);
        return;
    }
    v->sv = v->name[0] == '@'   ? (SV *)GvAV(v->gv)
            : v->name[0] == '%' ? (SV *)GvHV(v->gv)
                                : GvSV(v->gv);
    if (v->sv && v->gv != PL_envgv && v->gv != PL_argvgv && v->gv != PL_defgv
        && var != r->sig_var && !is_odd(v->sv))
        reach(aTHX_ r, v->sv);
}

/* All the names of a glob are what the program may use. */
static void
open_glob(pTHX_ rhei *r, GV *gv)
{
    const char *c;
    if (!gv || !HvHasNAME(GvSTASH(gv)))
        return;
    if (GvSTASH(gv) == PL_defstash && strEQ(GvNAME(gv), "SIG")) {
        give_up(aTHX_ r, "a use of *SIG");
        return;
    }
    for (c = SLOTS; *c; c++)
        reach_var(aTHX_ r, glob_var(aTHX_ r, gv, *c));
}

/* A scalar that perl itself writes, by whatever name it is known here. */
static bool
is_perls(pTHX_ rhei *r, const SV *sv)
{
    if (!r->perls) {
        STRLEN at;
        const HE *he;
        r->perls = (HV *)sv_2mortal((SV *)newHV());
        for (at = 0; at <= HvMAX(PL_defstash); at++)
            for (he = HvARRAY(PL_defstash)[at]; he; he = HeNEXT(he)) {
                const char *name = HeKEY(he);
                const SV *its =
                    isGV_with_GP(HeVAL(he)) ? GvSV((GV *)HeVAL(he)) : NULL;
                if (its && (U8)name[0] < 128 && !isIDFIRST_A(name[0]))
                    (void)hv_store(r->perls, (const char *)&its, sizeof(its),
                                   newSV(0), 0);
            }
    }
    return hv_exists(r->perls, (const char *)&sv, sizeof(sv));
}

static void
reach_handler(pTHX_ rhei *r, SV *sv)
{
    CV *cv;
    if (!sv)
        return;
    if (SvROK(sv)) {
        reach(aTHX_ r, SvRV(sv));
        return;
    }
    if (!SvPOK(sv) || !SvCUR(sv))
        return;
    cv = get_cvn_flags(SvPVX(sv), SvCUR(sv), SvUTF8(sv));
    if (cv && CvROOT(cv))
        reach(aTHX_ r, (SV *)cv);
}

/* What perl calls when an object of that class is gone. */
static void
reach_destroy(pTHX_ rhei *r, HV *stash)
{
    AV *kin = stash && HvHasNAME(stash) ? mro_get_linear_isa(stash) : NULL;
    SSize_t i;
    int turn;
    bool stub;
    for (turn = 0; turn < 2; turn++)
        for (i = 0; kin && i <= av_top_index(kin); i++) {
            const CV *cv = sub_in(aTHX_ gv_stashsv(*av_fetch(kin, i, 0), 0),
                                  turn ? newSVpvs_flags("AUTOLOAD", SVs_TEMP)
                                       : newSVpvs_flags("DESTROY", SVs_TEMP),
                                  &stub);
            if (!cv)
                continue;
            reach(aTHX_ r, (SV *)cv);
            return;
        }
}

/* The file of that name, or NULL if the program had it when it started.
 * new_in: it is wanted for that package if nobody knew it. */
static file *
file_of(pTHX_ rhei *r, SV *name, int want, HV *new_in)
{
    file *f;
    if (!want
        && (hv_exists_ent(r->had, name, 0) || looks_like_number(name)
            || text_is(aTHX_ name, "Carp.pm")))
        return NULL;
    for (f = r->files; f; f = f->next)
        if (f->want == want && sv_eq(f->name, name))
            return f;
    if (!new_in)
        return NULL;
    f = TAKE(&r->memory, 1, file);
    f->package = new_in;
    f->name = keep_text(aTHX_ r, newSVsv(name));
    f->want = want;
    f->asked = r->file;
    f->asked_line = r->line;
    f->flag.var = f->loaded.var = -1;
    for (f->first = r->files; f->first && !sv_eq(f->first->name, name);
         f->first = f->first->next)
        NOOP;
    if (!f->first)
        f->first = f;
    *r->last_file = f;
    r->last_file = &f->next;
    return f;
}

/* What an op and those in it use. */
static void
reach_from(pTHX_ rhei *r, op_t *o, bool in_loop)
{
    op_t *k;
    int i;
    if (o->type == OP_RV2GV && o->first && o->first->type == OP_GV
        && o->first->callee && isGV_with_GP(o->first->callee))
        open_glob(aTHX_ r, (GV *)o->first->callee);
    if (o->type == OP_RV2GV
        || ((o->type == OP_RV2SV || o->type == OP_RV2AV || o->type == OP_RV2HV)
            && o->var < 0 && !(o->private & HINT_STRICT_REFS))
        || o->type == OP_RV2CV
        || (o->type == OP_ENTERSUB && !(o->private & HINT_STRICT_REFS)))
        r->asks = TRUE;
    if (o->type == OP_CHDIR)
        r->changes_dir = TRUE;
    if (o->type == OP_OPEN || o->type == OP_SYSOPEN || o->type == OP_RENAME
        || o->type == OP_LINK || o->type == OP_SYMLINK || o->type == OP_SYSTEM
        || o->type == OP_BACKTICK || o->type == OP_EXEC || o->type == OP_FORK
        || o->type == OP_CHDIR)
        r->writes_files = TRUE;
    if (o->var >= 0 && r->here && r->here->from) {
        const struct {
            IV var;
            const file *f;
        } use = {o->var, r->here->from};
        if (!r->uses)
            r->uses = newHV();
        (void)hv_store(r->uses, (const char *)&use, sizeof(use), &PL_sv_yes,
                       0);
    }
    if (o->var >= 0 && r->vars[o->var].gv == PL_incgv)
        r->names_inc = TRUE;
    if (o->var >= 0 && o->type != OP_RV2GV) {
        r->vars[o->var].named = TRUE;
        reach_var(aTHX_ r, o->var);
        if (in_loop && o->private & OPpLVAL_INTRO)
            r->vars[o->var].in_loop = TRUE;
    }
    if (o->type == OP_SORT || o->type == OP_ENTERSUB)
        for (i = 0; i < o->nmore; i++)
            reach_var(aTHX_ r, o->more[i]);
    if ((o->type == OP_REQUIRE || o->type == OP_DOFILE) && !o->is_unread) {
        const int want = o->type == OP_REQUIRE ? 0 : o->flags & OPf_WANT;
        r->line = o->line;
        r->file = o->file;
        if (o->first && o->first->type == OP_CONST && o->first->constant.set
            && r->sets[o->first->constant.set].n == 1
            && (o->type == OP_REQUIRE || want))
            (void)file_of(aTHX_ r,
                          r->atoms[r->sets[o->first->constant.set].at[0]].text,
                          want == G_VOID ? G_SCALAR : want,
                          o->stash ? o->stash : PL_defstash);
        else
            r->asks = TRUE;
    }
    if (o->data)
        reach(aTHX_ r, SvRV(o->data));
    /* the name of a class, or of a handler */
    if (o->constant.set && r->sets[o->constant.set].n == 1
        && r->atoms[r->sets[o->constant.set].at[0]].kind == TEXT) {
        SV *name = r->atoms[r->sets[o->constant.set].at[0]].text;
        if (r->sig_var >= 0)
            reach_handler(aTHX_ r, name);
        if (SvCUR(name))
            reach_destroy(aTHX_ r, gv_stashsv(name, 0));
    }
    if (o->type == OP_RV2CV) { /* \&f of a sub in C */
        k = code_kid(o);
        if (k && k->type == OP_GV && k->callee)
            (void)sub_in_c(aTHX_ r,
                           isGV_with_GP(k->callee) ? GvCV((GV *)k->callee)
                                                   : (CV *)k->callee,
                           TRUE);
    }
    if (o->callee) {
        CV *cv = isGV_with_GP(o->callee)         ? GvCV((GV *)o->callee)
                 : SvTYPE(o->callee) == SVt_PVCV ? (CV *)o->callee
                                                 : NULL;
        if (c_sub_of(aTHX_ cv, NULL))
            NOOP;
        else if (cv && (CvROOT(cv) || CvISXSUB(cv)))
            reach(aTHX_ r, (SV *)cv);
        else if (isGV_with_GP(
                     o->callee)) { /* perl may call an AUTOLOAD for it */
            bool stub;
            reach(aTHX_ r,
                  (SV *)sub_in(aTHX_ GvSTASH((GV *)o->callee),
                               newSVpvs_flags("AUTOLOAD", SVs_TEMP), &stub));
        }
    }
    if (o->method || o->type == OP_METHOD) {
        reach_method(aTHX_ r, newSVpvs_flags("AUTOLOAD", SVs_TEMP));
        if (o->method)
            reach_method(aTHX_ r, o->method);
    }
    /* the text of ->can('name') */
    if (o->type == OP_ENTERSUB && o->first) {
        for (k = o->first->type == OP_NULL && o->first->was == OP_LIST
                     ? o->first->first
                     : o->first;
             k && k->sibling; k = k->sibling)
            if (k->sibling->method
                && text_is(aTHX_ k->sibling->method, "can")
                && k->type == OP_CONST && r->sets[k->constant.set].n == 1)
                reach_method(aTHX_ r,
                             r->atoms[r->sets[k->constant.set].at[0]].text);
    }
    in_loop = in_loop || o->type == OP_LEAVELOOP || o->type == OP_GREPSTART
              || o->type == OP_MAPSTART || o->type == OP_ANYSTART
              || o->type == OP_SORT || o->type == OP_SUBSTCONT;
    for (k = o->first; k; k = k->sibling)
        if (k->type == OP_UNSTACK)
            in_loop = TRUE;
    for (k = o->first; k; k = k->sibling)
        if (!(k->type == OP_GV && o->var >= 0))
            reach_from(aTHX_ r, k, in_loop);
}

/* The variables that a sub holds on to. */
static void
reach_slots(pTHX_ rhei *r, const sub_t *sub, const CV *cv)
{
    SV **pad;
    int i;
    if (CvCLONE(cv) || !CvPADLIST(cv) || PadlistMAX(CvPADLIST(cv)) < 1)
        return;
    pad = PadARRAY(PadlistARRAY(CvPADLIST(cv))[1]);
    for (i = 0; i < sub->nslots; i++) {
        SV *in = pad[sub->slots[2 * i]];
        var_t *v = &r->vars[sub->slots[2 * i + 1]];
        if (!in)
            continue;
        if (!sub->is_main && !sub->is_file && !v->is_state
            && !PadnameOUTER(PadnamelistARRAY(
                PadlistNAMES(CvPADLIST(cv)))[sub->slots[2 * i]])) {
            if (has_value(in) && !sub->is_module)
                give_up(aTHX_ r,
                        "%s, a variable of a sub that a BEGIN block wrote",
                        v->name);
            continue;
        }
        /* a closure has its own */
        if (CvCLONED(cv)) {
            reach(aTHX_ r, in);
            continue;
        }
        if (!v->sv)
            v->sv = in;
        if ((sub->is_module && !sub->is_file) || has_value(in))
            reach(aTHX_ r, in);
    }
}

static bool
is_class(SV *object, const char *name)
{
    const char *of = HvNAME(SvSTASH(object));
    return of && strEQ(of, name);
}

/* An object of version, whose operators are all in C and change nothing. Its
 * value may be anything, so it is not followed. */
static bool
is_version(const SV *sv)
{
    return SvROK(sv) && SvOBJECT(SvRV(sv)) && is_class(SvRV(sv), "version");
}

/* %Config or %!, which are tied to objects that only give strings and numbers.
 */
static bool
is_config(const SV *sv)
{
    const MAGIC *mg = SvTYPE(sv) == SVt_PVHV && SvMAGICAL(sv)
                          ? mg_find(sv, PERL_MAGIC_tied)
                          : NULL;
    return mg && mg->mg_obj && SvROK(mg->mg_obj) && SvOBJECT(SvRV(mg->mg_obj))
           && (is_class(SvRV(mg->mg_obj), "Config")
               || is_class(SvRV(mg->mg_obj), "Errno"));
}

/* What a thing leads to. */
static void
reach_through(pTHX_ rhei *r, SV *sv)
{
    int i;
    if (is_config(sv))
        return;
    if (SvOBJECT(sv))
        reach_destroy(aTHX_ r, SvSTASH(sv));
    if (is_tied(sv) || SvTYPE(sv) == SVt_PVLV
        || (SvTYPE(sv) >= SVt_PVMG && SvMAGICAL(sv)
            && mg_find(sv, PERL_MAGIC_arylen))) {
        give_up(aTHX_ r,
                "data that is tied, which was there before the program ran");
        return;
    }
    switch (SvTYPE(sv)) {
    case SVt_PVAV:
        for (i = 0; i <= AvFILLp((AV *)sv); i++)
            reach(aTHX_ r, AvARRAY((AV *)sv)[i]);
        return;
    case SVt_PVHV: {
        STRLEN at;
        const HE *he;
        if (HvHasNAME((HV *)sv))
            return; /* (see is_stash) */
        for (at = 0; HvARRAY((HV *)sv) && at <= HvMAX((HV *)sv); at++)
            for (he = HvARRAY((HV *)sv)[at]; he; he = HeNEXT(he))
                if (HeVAL(he) != &PL_sv_placeholder)
                    reach(aTHX_ r, HeVAL(he));
        return;
    }
    case SVt_PVOBJ:
        for (i = 0; i <= ObjectMAXFIELD(sv); i++)
            reach(aTHX_ r, ObjectFIELDS(sv)[i]);
        return;
    case SVt_PVCV: {
        CV *cv = (CV *)sv;
        sub_t *sub = sub_of(aTHX_ r, cv);
        if (CvISXSUB(cv)) {
            if (CvCONST(cv) && CvXSUBANY(cv).any_ptr) {
                SV *given = (SV *)CvXSUBANY(cv).any_ptr;
                if (SvTYPE(given) == SVt_PVAV)
                    reach(aTHX_ r, given);
                else if (SvROK(given))
                    reach(aTHX_ r, SvRV(given));
            }
            if (CvSTASH(cv) && HvSTASH_IS_CLASS(CvSTASH(cv)))
                reach_class(aTHX_ r, CvSTASH(cv));
            return;
        }
        if (!CvROOT(cv))
            return;
        /* it was there before Devel::Rhei */
        if (!sub) {
            const OP *root = CvROOT(cv);
            sub = TAKE(&r->memory, 1, sub_t);
            sub->root = root;
            sub->is_module = TRUE;
            sub->stash = CvSTASH(cv);
            sub->name = keep_text(
                aTHX_ r, newSVpv(CvGV(cv) ? GvNAME(CvGV(cv)) : "__ANON__", 0));
            sub->full = keep_text(aTHX_ r, newSV(0));
            if (CvGV(cv))
                gv_efullname4(sub->full, CvGV(cv), NULL, TRUE);
            sub->cannot =
                keep_text(aTHX_ r, newSVpvs("it was read before Devel::Rhei"));
            sub->tree = TAKE(&r->memory, 1, op_t);
            sub->tree->type = OP_LEAVESUB;
            sub->tree->var = -1;
        }
        if (sub->is_module && !sub->reached)
            add_sub(r, sub);
        sub->reached = TRUE;
        if (!sub->cv)
            sub->cv = cv;
        reach_slots(aTHX_ r, sub, cv);
        return;
    }
    default:
        if (true_glob(sv))
            open_glob(aTHX_ r, true_glob(sv));
        else if (SvROK(sv) && !is_version(sv))
            reach(aTHX_ r, SvRV(sv));
    }
}

/* -- files that the program reads when it runs */

#define MY_CXT_KEY "Devel::Rhei::_guts" XS_VERSION
typedef struct {
    /* NULL before `use` and after the answer */
    rhei *program;
    peep_t original;
    CV *at_check;
} my_cxt_t;
START_MY_CXT

static void rhei_peep(pTHX_ OP *start);
static void look_at_vars(pTHX_ rhei *r, state *s);

#define MOST_TURNS 20
#define GO_ON \
    100 /* the status of a process that wants to read more files first */

#if defined(HAS_FORK) && defined(HAS_SIGACTION)
/* A process like this one goes on, and this one waits for it: 0 in the new
 * one, else 1, with the status. */
static int
other_process(pTHX_ int *status)
{
    struct sigaction none, old; /* the program must not hear of it */
    Pid_t pid;
    Zero(&none, 1, struct sigaction);
    none.sa_handler = SIG_DFL;
    sigaction(SIGCHLD, &none, &old);
    pid = PerlProc_fork();
    if (pid > 0)
        while (PerlProc_waitpid(pid, status, 0) < 0 && errno == EINTR)
            NOOP;
    if (pid < 0)
        *status = SIGKILL;
    sigaction(SIGCHLD, &old, NULL);
    return pid != 0;
}
#endif

/* perl runs the BEGIN blocks of a file that it compiles. Without -c the
 * program itself is still to run, so no file is read then. */
static bool
may_compile(pTHX_ rhei *r)
{
    if (!PL_minus_c)
        give_up(aTHX_ r, "a file that is read when the program runs, which "
                         "only a check with -c reads");
    return PL_minus_c;
}

static void
my_end(int status)
{
    PerlProc__exit(status);
}

/* Is it the code of the file that is compiled now, and not that of one which
 * it uses? */
static bool
compiles_file(pTHX_ const rhei *r)
{
    I32 i;
    int n = 0;
    if (r->compiles < 0 || PL_curstackinfo != r->compiles_in)
        return FALSE;
    for (i = r->compiles; i <= cxstack_ix; i++)
        if (CxTYPE(&cxstack[i]) == CXt_EVAL
            && (CxOLD_OP_TYPE(&cxstack[i]) == OP_REQUIRE
                || CxOLD_OP_TYPE(&cxstack[i]) == OP_DOFILE))
            n++;
    return n == 1;
}

/* What perl does in place of the first op of that code. */
static OP *
pp_not_run(pTHX)
{
    dSP;
    XPUSHs(&PL_sv_yes);
    PUTBACK;
    return PL_eval_root;
}

static const void *
what_it_does(const SV *callee)
{
    const CV *cv = isGV_with_GP(callee) ? GvCV((const GV *)callee) : NULL;
    return !cv            ? NULL
           : CvISXSUB(cv) ? (const void *)CvXSUB(cv)
                          : (const void *)CvROOT(cv);
}

/* A sub of the program gets another body when the file is read. */
static bool
has_first(pTHX_ const rhei *r, const GV *gv)
{
    int i;
    for (i = 0; r->opened && i < (int)av_count(r->opened); i++)
        if (AvARRAY(r->opened)[i] == (const SV *)gv)
            return TRUE;
    return FALSE;
}

static const node *with_leaf(pTHX_ rhei *r, const node *n, const leaf *l);

static void
gets_another(pTHX_ rhei *r, file *f, const sub_t *old)
{
    GV *gv = gv_fetchsv(old->full, 0, SVt_PVCV);
    leaf *l;
    int var;
    if (!gv || !isGV_with_GP(gv))
        return;
    var = glob_var(aTHX_ r, gv, '&');
    if (!r->opened)
        r->opened = newAV();
    av_push(r->opened, SvREFCNT_inc_simple_NN((SV *)gv));
    if (find(f->before, r->vars[var].key))
        return;
    l = TAKE(&r->memory, 1, leaf);
    l->node.key = r->vars[var].key;
    l->v.set = just(aTHX_ r, code_of(aTHX_ r, old));
    f->before = with_leaf(aTHX_ r, f->before, l);
}

/* The subs that a program calls must stay what they are when a file is
 * compiled. before: remember them. */
static void
same_subs(pTHX_ rhei *r, op_t *o, bool before)
{
    if (o->callee) {
        const void *now = what_it_does(o->callee);
        if (before)
            o->calls = now;
        else if (o->calls && o->calls != now
                 && !(isGV_with_GP(o->callee)
                      && has_first(aTHX_ r, (GV *)o->callee))) {
            r->line = o->line;
            r->file = o->file;
            give_up(aTHX_ r, "%s::%s, which a file defines again",
                    HvNAME(GvSTASH((GV *)o->callee)), GvNAME((GV *)o->callee));
        }
    }
    for (o = o->first; o; o = o->sibling)
        same_subs(aTHX_ r, o, before);
}

/* Does its name lead to that sub? */
static bool
leads_to(pTHX_ const sub_t *sub)
{
    const CV *cv = get_cvn_flags(SvPV_nolen(sub->full), SvCUR(sub->full),
                                 SvUTF8(sub->full));
    return cv && !CvISXSUB(cv) && CvROOT(cv) == sub->root;
}

static void
all_same_subs(pTHX_ rhei *r, file *f, bool before)
{
    sub_t *sub;
    if (!before)
        for (sub = r->subs; sub; sub = sub->next)
            if (sub->is_there && !leads_to(aTHX_ sub))
                gets_another(aTHX_ r, f, sub);
    for (sub = r->subs; sub && !r->gave_up; sub = sub->next) {
        same_subs(aTHX_ r, sub->tree, before);
        if (before && sub->root && sub->cv && !sub->is_c && SvCUR(sub->name)
            && strNE(SvPVX(sub->name), "__ANON__")
            && (sub->is_there = leads_to(aTHX_ sub)))
            /* so that no other sub gets its address */
            av_push(r->keep, SvREFCNT_inc_simple_NN((SV *)sub->cv));
    }
}

/* All that perl has in its memory now. */
static const node *
memory_now(pTHX_ rhei *r)
{
    state s;
    leaf *world;
    Zero(&s, 1, state);
    world = new_leaf(aTHX_ r, NULL, WORLD);
    world->v = of_type(ANY);
    put(aTHX_ r, &s, world);
    put_name(aTHX_ r, &s, MATCHED, just(aTHX_ r, ABSENT));
    look_at_vars(aTHX_ r, &s);
    return s.map;
}

/* `had`, and what only `n` has. */
static const node *
with_more(pTHX_ rhei *r, const node *had, const node *n)
{
    if (!n)
        return had;
    if (n->bit)
        return with_more(aTHX_ r, with_more(aTHX_ r, had, n->kid[0]),
                         n->kid[1]);
    return find(had, n->key) ? had : with_leaf(aTHX_ r, had, (const leaf *)n);
}

/* The op uses these of the glob. */
static void
touch(pTHX_ rhei *r, const GV *gv, const char *sigils)
{
    static const char *const OWN[] = {
        "strict",   "warnings",        "warnings::register",
        "Exporter", "Exporter::Heavy", "Carp",
        "constant", "feature",         "vars",
        "overload", "Config",          "utf8",
        "builtin",  "experimental"};
    const char *name, *pack, *path = PL_curcop ? CopFILE(PL_curcop) : NULL;
    file *f = r->compiling;
    char key[1 + sizeof(gv)];
    bool direct;
    unsigned i;
    if (!gv || !isGV_with_GP(gv) || !GvSTASH(gv) || !HvHasNAME(GvSTASH(gv)))
        return;
    name = GvNAME(gv);
    pack = HvNAME(GvSTASH(gv));
    /* shortcut: what a BEGIN block reads in $_, $@, %INC and the like may not
     * be the same later. Note them once a real file needs it */
    if (!isIDFIRST(*name) || strEQ(name, "_") || strEQ(name, "INC")
        || strEQ(name, "a") || strEQ(name, "b"))
        return;
    /* it asks only whether there is a handler for its own warnings */
    if (strEQ(name, "SIG") && PL_curcop
        && CopSTASH(PL_curcop) == gv_stashpvs("Exporter", 0))
        return;
    /* what these keep for themselves changes nothing */
    for (i = 0; i < C_ARRAY_LENGTH(OWN); i++)
        if (strEQ(pack, OWN[i]))
            return;
    direct = path && strlen(path) >= SvCUR(f->name)
             && strEQ(path + strlen(path) - SvCUR(f->name), SvPVX(f->name));
    Copy(&gv, key + 1, sizeof(gv), char);
    for (; *sigils; sigils++) {
        key[0] = *sigils;
        if (*sigils == '&') {
            const sub_t *sub = GvCV(gv) ? sub_of(aTHX_ r, GvCV(gv)) : NULL;
            r->line = f->asked_line;
            r->file = f->asked;
            if (direct && sub && sub->from && sub->from != f && sub->file
                && sub->from->sub && strEQ(sub->file, sub->from->sub->file))
                give_up(aTHX_ r, "%s, whose BEGIN blocks use %s",
                        SvPV_nolen(f->name), SvPV_nolen(sub->full));
        }
        else if (direct || !hv_exists(f->touched, key, sizeof(key)))
            (void)hv_store(f->touched, key, sizeof(key),
                           direct ? &PL_sv_yes : &PL_sv_no, 0);
    }
}

/* The same for what stands for one: a name leads to its glob, a reference to
 * none. */
static void
touch_sv(pTHX_ rhei *r, SV *sv, const char *sigils)
{
    if (!sv || SvROK(sv) || !(isGV_with_GP(sv) || SvPOK(sv)))
        return;
    touch(aTHX_ r,
          isGV_with_GP(sv) ? (GV *)sv : gv_fetchsv_nomg(sv, 0, SVt_PV),
          sigils);
}

static GV *
aux_gv(pTHX_ const UNOP_AUX_item *at)
{
    SV *sv = UNOP_AUX_item_sv(at);
    return (GV *)sv;
}

/* A sub that its BEGIN blocks call, such as an import, asks who calls it. What
 * it does then, it may do for the package that reads the file. */
static void
note_caller(pTHX_ file *f, SV *package)
{
    if (f && SvPOK(package)
        && sv_eq(package, sv_2mortal(newSVhek(HvNAME_HEK(f->package)))))
        f->in_package = TRUE;
}

/* What perl runs while it compiles a file: which variables and subs of others
 * does it use? */
static void
note_op(pTHX_ rhei *r, const OP *o)
{
    switch (o->op_type) {
    case OP_NEXTSTATE:
    case OP_DBSTATE:
        /* it runs in the package that reads the file. Of a `use` line, only
         * the arguments can tell */
        if (r->compiling && CopSTASH(cCOPx(o)) == r->compiling->package)
            while ((o = o->op_next) && o->op_type != OP_NEXTSTATE
                   && o->op_type != OP_DBSTATE && o->op_type != OP_LEAVESUB
                   && o->op_type != OP_LEAVEEVAL)
                if (o->op_type == OP_CONST)
                    note_caller(aTHX_ r->compiling, cSVOPx_sv(o));
                else if (o->op_type != OP_REQUIRE && o->op_type != OP_PUSHMARK
                         && o->op_type != OP_METHOD_NAMED
                         && o->op_type != OP_ENTERSUB)
                    r->compiling->in_package = TRUE;
        break;
    case OP_GVSV:
        touch(aTHX_ r, cGVOPx_gv(o), "$");
        break;
    case OP_GV:
        /* `local $SIG{__DIE__}` asks nothing */
        if (o->op_next && o->op_next->op_type == OP_RV2HV
            && o->op_next->op_next && o->op_next->op_next->op_type == OP_CONST
            && o->op_next->op_next->op_next
            && o->op_next->op_next->op_next->op_type == OP_HELEM
            && o->op_next->op_next->op_next->op_private & OPpLVAL_INTRO
            && strEQ(GvNAME(cGVOPx_gv(o)), "SIG"))
            break;
        touch(aTHX_ r, cGVOPx_gv(o),
              o->op_next
                      && (o->op_next->op_type == OP_ENTERSUB
                          || o->op_next->op_type == OP_RV2CV
                          || o->op_next->op_type == OP_DEFINED)
                  ? "&"
                  : "$@%");
        break;
    case OP_AELEMFAST:
        touch(aTHX_ r, cGVOPx_gv(o), "@");
        break;
    case OP_RV2SV:
        touch_sv(aTHX_ r, *PL_stack_sp, "$");
        break;
    case OP_RV2AV:
        touch_sv(aTHX_ r, *PL_stack_sp, "@");
        break;
    case OP_RV2HV:
        touch_sv(aTHX_ r, *PL_stack_sp, "%");
        break;
    case OP_RV2GV:
        touch_sv(aTHX_ r, *PL_stack_sp, "$@%");
        break;
    case OP_RV2CV:
        touch_sv(aTHX_ r, *PL_stack_sp, "&");
        break;
    case OP_METHOD:
    case OP_METHOD_NAMED:
    case OP_METHOD_SUPER:
    case OP_METHOD_REDIR:
    case OP_METHOD_REDIR_SUPER: {
        SV *in = PL_stack_base[TOPMARK + 1];
        HV *stash = SvROK(in) ? (SvOBJECT(SvRV(in)) ? SvSTASH(SvRV(in)) : NULL)
                    : SvPOK(in) ? gv_stashsv(in, 0)
                                : NULL;
        const AV *classes =
            stash && HvHasNAME(stash) ? mro_get_linear_isa(stash) : NULL;
        SSize_t i;
        for (i = 0; classes && i <= AvFILLp(classes); i++) {
            HV *of = gv_stashsv(AvARRAY(classes)[i], 0);
            GV **at = of ? (GV **)hv_fetchs(of, "ISA", 0) : NULL;
            if (at)
                touch(aTHX_ r, *at, "@");
        }
        break;
    }
    case OP_REQUIRE:
        if (SvPOK(*PL_stack_sp) && !SvVOK(*PL_stack_sp)
            && !SvNIOK(*PL_stack_sp)
            && hv_exists_ent(GvHVn(PL_incgv), *PL_stack_sp, 0)) {
            const file *f;
            r->line = r->compiling->asked_line;
            r->file = r->compiling->asked;
            for (f = r->files; f; f = f->next)
                if (f != r->compiling && f->how == IS_READ
                    && sv_eq(f->name, *PL_stack_sp))
                    give_up(aTHX_ r,
                            "%s, which uses %s, a file that is read when the "
                            "program runs",
                            SvPV_nolen(r->compiling->name),
                            SvPV_nolen(f->name));
        }
        break;
    case OP_ENTERSUB: {
        const SV *sv = *PL_stack_sp;
        const CV *cv = isGV_with_GP(sv) ? GvCV((const GV *)sv)
                       : SvROK(sv)      ? (const CV *)SvRV(sv)
                                        : (const CV *)sv;
        const sub_t *sub;
        if (!cv || SvTYPE(cv) != SVt_PVCV)
            break;
        if (CvISXSUB(cv)) {
            /* `use Module 2` */
            if (CvGV(cv) && strEQ(GvNAME(CvGV(cv)), "VERSION")
                && PL_stack_base + TOPMARK < PL_stack_sp) {
                SV *in = PL_stack_base[TOPMARK + 1];
                HV *stash = SvROK(in) ? NULL : gv_stashsv(in, 0);
                GV **at = stash ? (GV **)hv_fetchs(stash, "VERSION", 0) : NULL;
                if (at && isGV_with_GP(*at))
                    touch(aTHX_ r, *at, "$");
            }
            break;
        }
        sub = CvPADLIST(cv) && !CvSPECIAL(cv) ? sub_of(aTHX_ r, cv) : NULL;
        if (sub && sub->from != r->compiling) {
            char key[1 + sizeof(sub)] = "f";
            Copy(&sub, key + 1, sizeof(sub), char);
            (void)hv_store(r->compiling->touched, key, sizeof(key), &PL_sv_no,
                           0);
        }
        break;
    }
    case OP_MULTIDEREF: {
        const UNOP_AUX_item *at = cUNOP_AUXx(o)->op_aux;
        UV actions = at->uv;
        while (1) {
            switch (actions & MDEREF_ACTION_MASK) {
            case MDEREF_reload:
                actions = (++at)->uv;
                continue;
            case MDEREF_AV_gvav_aelem:
                touch(aTHX_ r, aux_gv(aTHX_++ at), "@");
                break;
            case MDEREF_HV_gvhv_helem:
                at++;
                if (!(o->op_private & OPpLVAL_INTRO && aux_gv(aTHX_ at)
                      && strEQ(GvNAME(aux_gv(aTHX_ at)), "SIG")))
                    touch(aTHX_ r, aux_gv(aTHX_ at), "%");
                break;
            case MDEREF_AV_gvsv_vivify_rv2av_aelem:
            case MDEREF_HV_gvsv_vivify_rv2hv_helem:
                touch(aTHX_ r, aux_gv(aTHX_++ at), "$");
                break;
            case MDEREF_AV_padsv_vivify_rv2av_aelem:
            case MDEREF_HV_padsv_vivify_rv2hv_helem:
            case MDEREF_AV_padav_aelem:
            case MDEREF_HV_padhv_helem:
                at++;
                break;
            case MDEREF_AV_pop_rv2av_aelem:
                touch_sv(aTHX_ r, *PL_stack_sp, "@");
                break;
            case MDEREF_HV_pop_rv2hv_helem:
                touch_sv(aTHX_ r, *PL_stack_sp, "%");
                break;
            default:
                break;
            }
            switch (actions & MDEREF_INDEX_MASK) {
            case MDEREF_INDEX_none:
                return;
            case MDEREF_INDEX_gvsv:
                touch(aTHX_ r, aux_gv(aTHX_++ at), "$");
                break;
            default:
                at++;
                break;
            }
            if (actions & MDEREF_FLAG_last)
                return;
            actions >>= MDEREF_SHIFT;
        }
    }
    default:
        break;
    }
}

/* As perl's own loop, but it looks at each op first. */
static int
run_and_note(pTHX)
{
    dMY_CXT;
    SSize_t at;
    while (PL_op) {
        if (MY_CXT.program && MY_CXT.program->compiling)
            note_op(aTHX_ MY_CXT.program, PL_op);
        /* the place of what `caller` gives: it takes that of its argument */
        at = PL_op->op_type != OP_CALLER ? -1
                                         : PL_stack_sp - PL_stack_base
                                               + !(PL_op->op_private & 1);
        PL_op = PL_op->op_ppaddr(aTHX);
        if (at >= 0 && PL_stack_base + at <= PL_stack_sp && MY_CXT.program)
            note_caller(aTHX_ MY_CXT.program->compiling, PL_stack_base[at]);
        PERL_ASYNC_CHECK();
    }
    TAINT_NOT;
    return 0;
}

/* A number for what a scalar has, without what it leads to. */
static UV
scalar_now(pTHX_ const SV *sv)
{
    UV n = PTR2UV(sv);
    if (!sv || SvTYPE(sv) >= SVt_PVAV)
        return n;
    if (SvROK(sv))
        return n + 3 * PTR2UV(SvRV(sv));
    if (SvPOK(sv)) {
        U32 hash;
        PERL_HASH(hash, SvPVX_const(sv), SvCUR(sv));
        return n + 5 * (UV)hash + 7;
    }
    if (SvIOK(sv))
        return n + 11 * SvUVX(sv) + 13;
    if (SvNOK(sv)) {
        U32 hash;
        const NV nv = SvNVX(sv);
        PERL_HASH(hash, (const char *)&nv, sizeof(double));
        return n + 17 * (UV)hash + 19;
    }
    return n + (SvOK(sv) ? 1 : 0);
}

/* A number for the names that a package has and what they lead to, without the
 * packages in it, or what is inside of what an element refers to. (Code that
 * gets there by the name of the package has it from caller.) */
static UV
names_now(pTHX_ HV *stash)
{
    UV all = 0;
    HE *e;
    hv_iterinit(stash);
    while ((e = hv_iternext(stash))) {
        STRLEN len;
        const char *key = HePV(e, len);
        const SV *sv = HeVAL(e);
        UV one = 1;
        SSize_t i;
        if (!isIDFIRST(*key) || strnEQ(key, "_<", 2) || strEQ(key, "BEGIN")
            || (len > 1 && strEQ(key + len - 2, "::")))
            continue;
        /* (perl's own) */
        if (stash == PL_defstash
            && (strEQ(key, "INC") || strEQ(key, "_") || strEQ(key, "ENV")))
            continue;
        if (isGV_with_GP(sv)) {
            const GV *gv = (const GV *)sv;
            const CV *cv = GvCVGEN(gv) ? NULL : GvCV(gv);
            const AV *av = GvAV(gv);
            HV *hv = GvHV(gv);
            if (GvSV(gv))
                one += 19 * scalar_now(aTHX_ GvSV(gv));
            /* a sub that is made again keeps its place */
            if (cv)
                one += PTR2UV(cv)
                       + 3
                             * (CvISXSUB(cv) ? PTR2UV(CvXSUBANY(cv).any_ptr)
                                             : PTR2UV(CvROOT(cv)));
            if (av)
                one += 5 * PTR2UV(av) + 7 * (UV)(AvFILLp(av) + 1);
            if (av && !is_tied((SV *)av))
                for (i = 0; i <= AvFILLp(av); i++)
                    one += (2 * (UV)i + 3) * scalar_now(aTHX_ AvARRAY(av)[i]);
            if (hv)
                one += 11 * PTR2UV(hv) + 13 * (UV)HvUSEDKEYS(hv);
            if (hv && !is_tied((SV *)hv) && HvTOTALKEYS(hv)) {
                STRLEN at;
                const HE *he;
                for (at = 0; at <= HvMAX(hv); at++)
                    for (he = HvARRAY(hv)[at]; he; he = HeNEXT(he))
                        one += (2 * (UV)HeHASH(he) + 1)
                               * scalar_now(aTHX_ HeVAL(he));
            }
            one += 17 * PTR2UV(GvIOp(gv));
        }
        else if (SvROK(sv))
            one += PTR2UV(SvRV(sv));
        all += one * (2 * (UV)HeHASH(e) + 1);
    }
    return all;
}

/* perl compiles the file and all that it uses, and does not run it. */
static void
compile(pTHX_ rhei *r, file *f)
{
    dMY_CXT;
    dJMPENV;
    int ret;
    U32 i;
    UV names;
    SV *code = newSVpvf("package %" HEKf "; %s q%c%" SVf "%c",
                        HEKfARG(HvNAME_HEK(f->package)),
                        f->want ? "do" : "require", 0, SVfARG(f->name), 0);
    CV *const ignore = get_cv("Devel::Rhei::_ignore", 0);
    const bool is_ascii =
        is_utf8_invariant_string((const U8 *)HEK_KEY(HvNAME_HEK(f->package)),
                                 HEK_LEN(HvNAME_HEK(f->package)));
    AV *const paths = GvAVn(PL_incgv);
    for (i = 0; i < av_count(paths); i++)
        if (SvROK(*av_fetch(paths, i, 1))) {
            give_up(aTHX_ r, "a file that a hook in @INC may give");
            return;
        }
    /* the address of each must stay its own */
    for (i = 0; i < r->ndata; i++)
        SvREFCNT_inc_simple_void_NN(r->data[i]);
    /* perl reads such a name only in a text that is utf8, and then the path
     * would be another one */
    if (!is_ascii) {
        if (!is_utf8_invariant_string((const U8 *)SvPVX(f->name),
                                      SvCUR(f->name))) {
            give_up(aTHX_ r,
                    "%s, which is read in a package whose name is not ASCII",
                    SvPV_nolen(f->name));
            return;
        }
        sv_utf8_upgrade(code);
    }
    av_push(r->keep, SvREFCNT_inc_simple_NN((SV *)f->package));
    r->compiled = NULL;
    names = names_now(aTHX_ f->package);
    JMPENV_PUSH(ret);
    if (!ret) {
        ENTER;
        SAVETMPS;
        save_scalar(PL_errgv);
        SAVEGENERICSV(PL_diehook);
        PL_diehook = NULL;
        SAVEGENERICSV(PL_warnhook);
        PL_warnhook = SvREFCNT_inc_simple_NN((SV *)ignore);
        SAVESPTR(PL_peepp);
        PL_peepp = rhei_peep;
        SAVEGENERICPV(PL_inplace);
        PL_inplace = NULL;
        SAVESPTR(PL_runops);
        PL_runops = run_and_note;
        f->touched = newHV();
        r->compiling = f;
        MY_CXT.program = r;
        r->compiles = cxstack_ix + 1;
        r->compiles_in = PL_curstackinfo;
        eval_sv(code, G_EVAL | G_DISCARD | (f->want ? f->want : G_SCALAR));
        r->line = f->asked_line;
        r->file = f->asked;
        if (SvTRUE(ERRSV) || (f->want && !r->compiled))
            f->how = IS_LOST;
        else if ((PL_warnhook && PL_warnhook != (SV *)ignore
                  && !(SvROK(PL_warnhook)
                       && SvRV(PL_warnhook) == (SV *)ignore))
                 || (PL_diehook && SvOK(PL_diehook)))
            give_up(aTHX_ r, "%s, which sets a handler when it is compiled",
                    SvPV_nolen(f->name));
        else
            f->how = IS_READ;
        FREETMPS;
        LEAVE;
    }
    JMPENV_POP;
    MY_CXT.program = NULL;
    r->compiling = NULL;
    r->compiles = -1;
    r->many_turn = 1;
    /* nothing is left of what perl was doing */
    if (ret) {
        r->line = f->asked_line;
        r->file = f->asked;
        r->causes = NULL;
        give_up(aTHX_ r, "%s, which ends the program when it is compiled",
                SvPV_nolen(f->name));
        PerlIO_printf(Perl_error_log, "%s types not checked: %" SVf ".\n",
                      PL_origfilename, SVfARG(r->gave_up));
        if (r->is_child)
            my_end(2);
        my_exit(2);
    }
    SvREFCNT_dec(code);
    if (!r->gave_up && !HvENAME_HEK(f->package))
        give_up(aTHX_ r, "%s, which removes the package that reads it",
                SvPV_nolen(f->name));
    if (r->gave_up || f->how == IS_LOST)
        return;
    if (names_now(aTHX_ f->package) != names)
        f->in_package = TRUE;
    f->sub = r->compiled;
    if (!f->sub) {
        give_up(aTHX_ r, "%s, which perl did not compile",
                SvPV_nolen(f->name));
        return;
    }
    f->sub->is_once = !f->want;
    add_sub(r, f->sub);
    f->sub->reached = TRUE;
    reach_slots(aTHX_ r, f->sub, f->sub->cv);
}

/* Reads one more file. TRUE: what the program can reach is more than before,
 * or may be. */
static bool
read_files(pTHX_ rhei *r)
{
    file *f, *before = NULL;
    const node *now;
    int i;
    for (f = r->files; f && f->how != WANTED; f = f->next)
        if (!f->after)
            before = f;
    if (!f && !before)
        return FALSE;
    if (f) {
        r->line = f->asked_line;
        r->file = f->asked;
    }
    if (!may_compile(aTHX_ r))
        return FALSE;
    now = memory_now(aTHX_ r);
    if (before)
        before->after = now;
    if (!f || r->gave_up)
        return FALSE;
    f->before = now;
    f->paths = newAVav(GvAVn(PL_incgv));
    av_push(r->keep, (SV *)f->paths);
    if (!f->want && hv_exists_ent(GvHVn(PL_incgv), f->name, 0)) {
        f->how = IS_USED;
        f->after = now;
        return TRUE;
    }
    all_same_subs(aTHX_ r, f, TRUE);
    compile(aTHX_ r, f);
    if (!r->gave_up)
        all_same_subs(aTHX_ r, f, FALSE);
    hv_clear(r->methods);
    for (i = 0; i < r->nvars; i++)
        if (r->vars[i].gv)
            r->vars[i].reached = FALSE;
    return !r->gave_up;
}

/* From the subs of the program: all other subs and data that it can reach. */
static void
gather(pTHX_ rhei *r)
{
    sub_t *sub;
    U32 done = 0;
    int i, inc = -1;
    r->sig_var = -1;
    if (!r->had)
        r->had = newHVhv(GvHVn(PL_incgv));
again:
    if (r->files)
        reach_var(aTHX_ r, inc = glob_var(aTHX_ r, PL_incgv, '%'));
    for (i = 0; r->opened && i < (int)av_count(r->opened); i++)
        open_glob(aTHX_ r, (GV *)AvARRAY(r->opened)[i]);
    /* (no class has this name) */
    r->some_class = atom_of_text(aTHX_ r, newSVpvs_flags("\0", SVs_TEMP));
    r->args = glob_var(aTHX_ r, PL_defgv, '@');
    r->topic = glob_var(aTHX_ r, PL_defgv, '$');
    r->argv = glob_var(
        aTHX_ r, PL_argvgv ? PL_argvgv : gv_fetchpvs("ARGV", GV_ADD, SVt_PVAV),
        '@');
    if (r->sig_var < 0) {
        GV *gv = gv_fetchpvs("SIG", GV_ADD, SVt_PVHV);
        bool some = PL_warnhook || PL_diehook;
        for (i = 0; PL_psig_ptr && i < SIG_SIZE; i++)
            if (PL_psig_ptr[i])
                some = TRUE;
        for (i = 0; i < r->nvars; i++)
            if (r->vars[i].gv == gv && r->vars[i].name[0] == '%')
                some = TRUE;
        if (some) {
            r->sig_var = glob_var(aTHX_ r, gv, '%');
            reach_var(aTHX_ r, r->sig_var);
            reach_handler(aTHX_ r, PL_warnhook);
            reach_handler(aTHX_ r, PL_diehook);
            for (i = 0; PL_psig_ptr && i < SIG_SIZE; i++)
                reach_handler(aTHX_ r, PL_psig_ptr[i]);
        }
        for (i = 0; PL_unitcheckav && i < (int)av_count(PL_unitcheckav); i++)
            reach(aTHX_ r, AvARRAY(PL_unitcheckav)[i]);
        for (i = 0; PL_checkav && i < (int)av_count(PL_checkav); i++)
            if (!CvISXSUB((CV *)AvARRAY(PL_checkav)[i]))
                reach(aTHX_ r, AvARRAY(PL_checkav)[i]);
        for (i = 0; PL_initav && i < (int)av_count(PL_initav); i++)
            reach(aTHX_ r, AvARRAY(PL_initav)[i]);
    }
    reach_var(aTHX_ r, r->args);
    reach_var(aTHX_ r, r->topic);
    reach_var(aTHX_ r, r->argv);
    for (sub = r->subs; sub && !r->gave_up; sub = sub->next) {
        if (sub->is_main)
            reach_slots(aTHX_ r, sub, sub->cv);
        r->line = sub->line;
        r->file = sub->file;
        r->here = sub;
        reach_from(aTHX_ r, sub->tree, !sub->is_main && !sub->is_once);
        r->here = NULL;
        reach_destroy(aTHX_ r, sub->stash);
        /* (see read_loose) */
        if (sub->is_method && HvSTASH_IS_CLASS(sub->stash))
            reach_class(aTHX_ r, sub->stash);
        for (i = 0; i < sub->nslots; i++)
            r->vars[sub->slots[2 * i + 1]].reached = TRUE;
        while (done < r->ndata && !r->gave_up)
            reach_through(aTHX_ r, r->data[done++]);
    }
    /* what it has for each file, before perl compiles one */
    if (r->files && inc < 0 && !r->gave_up) {
        reach_var(aTHX_ r, inc = glob_var(aTHX_ r, PL_incgv, '%'));
        while (done < r->ndata && !r->gave_up)
            reach_through(aTHX_ r, r->data[done++]);
    }
    if (!r->gave_up && read_files(aTHX_ r)) {
        done = 0;
        goto again;
    }
    /* open(..., ':via(Class)') */
    if (!r->gave_up && some_sub(r, "PUSHED"))
        give_up(aTHX_ r, "a layer for files that is written in Perl");
}

/* What stands for a thing in memory. */
static atom
atom_of(pTHX_ rhei *r, SV *sv)
{
    SV **known = hv_fetch(r->data_at, (const char *)&sv, sizeof(sv), 0);
    const svtype type = SvTYPE(sv);
    atom a;
    if (!known)
        return ABSENT;
    if (SvUVX(*known))
        return (atom)SvUVX(*known);
    if (type == SVt_PVCV) {
        const sub_t *sub = find_sub(r, (CV *)sv);
        /* one that is written in C */
        if (!sub)
            return WORLD;
        a = CvCLONED((CV *)sv)
                ? atom_by(aTHX_ r, BY_SV, CODE, PTR2UV(sv), (U32)sub->index)
                : code_of(aTHX_ r, sub);
    }
    else
        a = atom_by(aTHX_ r, BY_SV,
                    type == SVt_PVAV                       ? ARRAY
                    : type == SVt_PVHV                     ? HASH
                    : type == SVt_PVOBJ                    ? FIELDS
                    : isGV_with_GP(sv) || type == SVt_PVIO ? GLOB_
                                                           : CELL,
                    PTR2UV(sv), 0);
    r->atoms[a].taken = TRUE;
    if (type == SVt_PVHV && HvHasNAME((HV *)sv))
        r->atoms[a].is_stash = TRUE;
    /* a write to it dies, so it keeps what it had */
    if (SvREADONLY(sv))
        (void)now_many(r, a);
    sv_setuv(*known, a);
    return a;
}

/* The value of a scalar that was there. */
static value_t
value_before(pTHX_ rhei *r, SV *sv, const char *name)
{
    value_t v = NOTHING_YET;
    if (!sv || !SvOK(sv))
        return of_type(UNDEF);
    /* the subs will be read apart, where nothing asks for it */
    if (r->ndata > MOST_DATA)
        return of_type(ANY);
    if (is_odd(sv) || is_version(sv))
        return of_type(ANY);
    if (SvROK(sv)) {
        const atom a = atom_of(aTHX_ r, SvRV(sv));
        if (a == ABSENT)
            give_up(aTHX_ r,
                    "%s, which had a reference before the program ran", name);
        else
            v = refs_to(aTHX_ r, just(aTHX_ r, a));
        return SvWEAKREF(sv) ? with_type(aTHX_ r, v, UNDEF) : v;
    }
    if (true_glob(sv) && glob_atom(aTHX_ r, true_glob(sv)))
        return glob_value(aTHX_ r,
                          just(aTHX_ r, glob_atom(aTHX_ r, true_glob(sv))));
    v = of_type(type_of(aTHX_ sv));
    /* it was a number once, so perl does not warn again */
    if (v.type & WORD && SvNIOKp(sv))
        return of_type(STR);
    return v.type & (GLOB | BOOL_ | DUAL)
               ? v
               : of_text(aTHX_ r, sv_mortalcopy(sv));
}

/* The one that stands for all the parts of a big container that are not kept
 * apart. */
static void
load_rest(pTHX_ rhei *r, atom rest, SV *sv)
{
    SV **known =
        sv ? hv_fetch(r->data_at, (const char *)&sv, sizeof(sv), 0) : NULL;
    if (known && !SvUVX(*known))
        sv_setuv(*known, rest);
}

static int
by_part(const void *a, const void *b)
{
    const atom p = ((const part_t *)a)->part, q = ((const part_t *)b)->part;
    return p < q ? -1 : p > q;
}

/* The parts of a container, each with the cell of what is there. */
static const shape *
shape_before(pTHX_ rhei *r, SV *sv, atom a)
{
    const atom rest = atom_by(aTHX_ r, BY_PART, CELL, a, THE_REST);
    shape *to;
    SSize_t i;
    if (SvTYPE(sv) == SVt_PVAV) {
        const SSize_t n = AvFILLp((AV *)sv) + 1;
        SV **at = AvARRAY((AV *)sv);
        to = new_shape(aTHX_ r, (U32)(n > MOST_AT ? MOST_AT : n));
        for (i = 0; i < n; i++) {
            if (i >= MOST_AT)
                load_rest(aTHX_ r, rest, at[i]);
            else
                to->at[i].part = (atom)i;
        }
        for (i = 0; i < n; i++) {
            const set_t cells =
                just(aTHX_ r, at[i] ? atom_of(aTHX_ r, at[i]) : ABSENT);
            if (i < MOST_AT)
                to->at[i].cells = cells;
            else
                to->rest =
                    both(aTHX_ r, to->rest, without(aTHX_ r, cells, ABSENT));
        }
        return to;
    }
    if (SvTYPE(sv) == SVt_PVOBJ) {
        to = new_shape(aTHX_ r, (U32)(ObjectMAXFIELD(sv) + 1));
        to->n = 0;
        for (i = 0; i <= ObjectMAXFIELD(sv); i++)
            if (ObjectFIELDS(sv)[i]) {
                to->at[to->n].part = field_name(aTHX_ r, (int)i);
                to->at[to->n++].cells =
                    just(aTHX_ r, atom_of(aTHX_ r, ObjectFIELDS(sv)[i]));
            }
        qsort(to->at, to->n, sizeof(part_t), by_part);
        return to;
    }
    {
        HV *hv = (HV *)sv;
        const bool is_big = HvUSEDKEYS(hv) > MOST_KEPT;
        STRLEN at;
        HE *he;
        to = new_shape(aTHX_ r, is_big ? 0 : (U32)HvTOTALKEYS(hv));
        to->n = 0;
        for (at = 0; HvARRAY(hv) && at <= HvMAX(hv); at++)
            for (he = HvARRAY(hv)[at]; he; he = HeNEXT(he)) {
                if (HeVAL(he) == &PL_sv_placeholder)
                    continue;
                if (is_big) {
                    load_rest(aTHX_ r, rest, HeVAL(he));
                    to->rest = both(
                        aTHX_ r, to->rest,
                        without(aTHX_ r,
                                just(aTHX_ r, atom_of(aTHX_ r, HeVAL(he))),
                                ABSENT));
                }
                else {
                    to->at[to->n].part = atom_of_text(
                        aTHX_ r, sv_2mortal(newSVhek(HeKEY_hek(he))));
                    to->at[to->n++].cells =
                        just(aTHX_ r, atom_of(aTHX_ r, HeVAL(he)));
                }
            }
        qsort(to->at, to->n, sizeof(part_t), by_part);
        return to;
    }
}

/* A write to %Config dies. */
static void
config_of(pTHX_ rhei *r, state *s, atom a)
{
    r->atoms[a].taken = now_many(r, a);
    put_shape(aTHX_ r, s, a, new_shape(aTHX_ r, 0));
    put_pair(aTHX_ r, s, a, of_type(STR), of_type(STR | INT | BOOL_ | UNDEF),
             FALSE);
}

static bool
ran_once(const op_t *o, SV **pad)
{
    const op_t *k;
    if (o->type == OP_ONCE && !SvPADSTALE(pad[o->targ]))
        return TRUE;
    for (k = o->first; k; k = k->sibling)
        if (ran_once(k, pad))
            return TRUE;
    return FALSE;
}

/* All that the program can reach, as it is when it starts. */
static void
load(pTHX_ rhei *r, state *s)
{
    U32 i, last;
    int k;
    for (i = 0; i < r->ndata;
         i++) /* first the big ones say what stands for their parts */
        if (SvTYPE(r->data[i]) == SVt_PVAV
            || (SvTYPE(r->data[i]) == SVt_PVHV
                && !HvHasNAME((HV *)r->data[i])))
            shape_before(aTHX_ r, r->data[i], atom_of(aTHX_ r, r->data[i]));
    last = r->ndata;
    for (i = 0; i < last && !r->gave_up; i++) {
        SV *sv = r->data[i];
        const atom a = atom_of(aTHX_ r, sv);
        const leaf *old = leaf_at(r, s, a);
        leaf *l;
        if (a == WORLD || a == ABSENT)
            continue;
        if (r->atoms[a].is_stash) {
            l = new_leaf(aTHX_ r, NULL, a);
            l->shape = new_shape(aTHX_ r, 0);
            put(aTHX_ r, s, l);
            continue;
        }
        if (is_config(sv)) {
            put(aTHX_ r, s, new_leaf(aTHX_ r, NULL, a));
            config_of(aTHX_ r, s, a);
            continue;
        }
        if (SvROK(sv) && SvWEAKREF(sv))
            r->atoms[a].weak = TRUE;
        l = new_leaf(aTHX_ r, NULL, a);
        if (SvTYPE(sv) == SVt_PVAV || SvTYPE(sv) == SVt_PVHV
            || SvTYPE(sv) == SVt_PVOBJ)
            l->shape = shape_before(aTHX_ r, sv, a);
        else if (r->atoms[a].kind == CELL)
            l->v = SvTYPE(sv) == SVt_REGEXP ? of_type(STR)
                   : is_perls(aTHX_ r, sv)
                       ? of_type(ANY)
                       : value_before(aTHX_ r, sv, "a variable");
        if (r->atoms[a].kind == CELL && is_perls(aTHX_ r, sv))
            (void)now_many(r, a);
        if (SvTYPE(sv) == SVt_REGEXP
            && RX_EXTFLAGS((REGEXP *)sv) & RXf_EVAL_SEEN)
            give_up(aTHX_ r, "code in a pattern");
        if (SvTYPE(sv) == SVt_PVCV && CvCLONED((CV *)sv)) {
            const sub_t *sub = find_sub(r, (CV *)sv);
            SV **pad = PadARRAY(PadlistARRAY(CvPADLIST((CV *)sv))[1]);
            if (ran_once(sub->tree, pad))
                give_up(aTHX_ r, "a state variable of a closure that ran "
                                 "before the program");
            for (k = 0; k < sub->nslots; k++)
                if (pad[sub->slots[2 * k]])
                    put_name(aTHX_ r, s,
                             atom_by(aTHX_ r, BY_PART, NAME, a,
                                     sub->slots[2 * k + 1]),
                             just(aTHX_ r,
                                  atom_of(aTHX_ r, pad[sub->slots[2 * k]])));
        }
        if (SvOBJECT(sv)) {
            SV *class = sv_2mortal(newSVhek(HvNAME_HEK(SvSTASH(sv))));
            if (SvTYPE(sv) != SVt_REGEXP)
                look_at_class(aTHX_ r, s, class, just(aTHX_ r, a), FALSE);
            l->classes = just(aTHX_ r, atom_of_text(aTHX_ r, class));
        }
        put(aTHX_ r, s, old ? meet_leaves(aTHX_ r, old, l) : l);
    }
}

/* (The value has magic, so value_before would not look at it.) */
static value_t
handler_before(pTHX_ rhei *r, SV *sv)
{
    atom a;
    if (!SvROK(sv))
        return SvPOK(sv) ? of_text(aTHX_ r, sv) : of_type(ANY);
    a = atom_of(aTHX_ r, SvRV(sv));
    return a == ABSENT ? of_type(WILD) : refs_to(aTHX_ r, just(aTHX_ r, a));
}

static void
look_at_vars(pTHX_ rhei *r, state *s)
{
    int i, k;
    for (i = 0; i < r->nvars; i++) {
        var_t *v = &r->vars[i];
        const char *name;
        const char sigil = v->name[0];
        SV *sv = v->sv, **known;
        leaf *l;
        r->line = v->line;
        if (!v->reached)
            continue;
        if (sigil == '&') {
            CV *cv = !v->gv || GvCVGEN(v->gv) ? NULL : GvCV(v->gv);
            const sub_t *in_c = cv ? sub_in_c(aTHX_ r, cv, FALSE) : NULL;
            if (!v->gv)
                continue;
            v->first =
                just(aTHX_ r, in_c               ? code_of(aTHX_ r, in_c)
                              : cv && CvROOT(cv) ? atom_of(aTHX_ r, (SV *)cv)
                                                 : ABSENT);
            put_name(aTHX_ r, s, v->key, v->first);
            continue;
        }
        known =
            sv ? hv_fetch(r->data_at, (const char *)&sv, sizeof(sv), 0) : NULL;
        if (sv && is_config(sv) && known) {
            if (!SvUVX(*known))
                sv_setuv(*known, v->own);
        }
        if (v->gv) {
            name = GvNAME(v->gv);
            if (sv && is_tied(sv) && v->gv != PL_envgv && !is_config(sv)
                && !(sigil == '%' && GvSTASH(v->gv) == PL_defstash
                     && (strEQ(name, "+") || strEQ(name, "-"))))
                give_up(aTHX_ r, "%s, which is tied", v->name);
            v->perls = !(sv && is_config(sv))
                       && ((GvSTASH(v->gv) == PL_defstash && (U8)name[0] < 128
                            && !isIDFIRST_A(name[0]))
                           || strEQ(name, "REGMARK") || strEQ(name, "REGERROR")
                           || (sv && (is_odd(sv) || is_perls(aTHX_ r, sv))
                               && v->gv != PL_envgv && i != r->sig_var));
            for (k = 0; k < i; k++)
                if (r->vars[k].gv && r->vars[k].reached
                    && r->vars[k].name[0] == sigil
                    && GvGP(r->vars[k].gv) == GvGP(v->gv))
                    give_up(aTHX_ r, "%s, which has another name too",
                            v->name);
        }
        else if (!known)
            continue; /* a `my` that nothing wrote yet */
        if (known && sigil == '%' && sv == (SV *)GvHV(PL_envgv)) {
            give_up(aTHX_ r, "%s, which has another name too", v->name);
            return;
        }
        if (known && !v->perls && !is_config(sv)) {
            if (!SvUVX(*known))
                sv_setuv(*known, v->own);
            if (sigil == '%' && HvHasNAME((HV *)sv))
                r->atoms[SvUVX(*known)].is_stash = TRUE;
            /* a write to it dies */
            if (SvREADONLY(sv))
                (void)now_many(r, SvUVX(*known));
            put_name(aTHX_ r, s, v->key, just(aTHX_ r, (atom)SvUVX(*known)));
            r->atoms[SvUVX(*known)].taken = TRUE;
            v->is_set = TRUE;
            if (v->in_loop && !v->gv)
                (void)now_many(r, SvUVX(*known));
            continue;
        }
        l = new_leaf(aTHX_ r, NULL, v->own);
        if (v->gv == PL_envgv && sigil == '%')
            r->env = v->own;
        if (sigil == '$')
            l->v = of_type(v->perls ? ANY : UNDEF);
        else
            l->shape = new_shape(aTHX_ r, 0);
        put(aTHX_ r, s, l);
        if (sv && is_config(sv)) {
            config_of(aTHX_ r, s, v->own);
            known = NULL;
        }
        put_name(aTHX_ r, s, v->key, just(aTHX_ r, v->own));
        if (i == r->sig_var) {
            r->sig = v->own;
            r->atoms[v->own].taken = now_many(r, v->own);
            put_pair(aTHX_ r, s, v->own, of_type(STR), of_type(UNDEF), FALSE);
            put_pair(aTHX_ r, s, v->own, of_type(STR),
                     of_text(aTHX_ r, newSVpvs_flags("IGNORE", SVs_TEMP)),
                     FALSE);
            if (PL_warnhook)
                put_pair(
                    aTHX_ r, s, v->own,
                    of_text(aTHX_ r, newSVpvs_flags("__WARN__", SVs_TEMP)),
                    handler_before(aTHX_ r, PL_warnhook), FALSE);
            if (PL_diehook)
                put_pair(aTHX_ r, s, v->own,
                         of_text(aTHX_ r, newSVpvs_flags("__DIE__", SVs_TEMP)),
                         handler_before(aTHX_ r, PL_diehook), FALSE);
            for (k = 0; PL_psig_ptr && k < SIG_SIZE; k++)
                if (PL_psig_ptr[k])
                    put_pair(aTHX_ r, s, v->own,
                             of_text(aTHX_ r,
                                     sv_2mortal(newSVpv(PL_sig_name[k], 0))),
                             handler_before(aTHX_ r, PL_psig_ptr[k]), FALSE);
            continue;
        }
        if (v->perls) {
            (void)now_many(r, v->own);
            continue;
        }
        if (i == r->args || !sv || is_config(sv))
            continue;
        if (sigil == '$')
            put_value(aTHX_ r, s, v->own, value_before(aTHX_ r, sv, v->name));
        if (v->gv == PL_argvgv && sigil == '@') {
            SSize_t e;
            /* a module may have put something there */
            for (e = 0; e < av_count((AV *)sv); e++) {
                SV **at = av_fetch((AV *)sv, e, 0);
                push_value(
                    aTHX_ r, s, v->own,
                    at && SvROK(*at)
                        ? of_type(WILD)
                        : value_before(aTHX_ r, at ? *at : NULL, v->name),
                    FALSE);
            }
        }
        if (v->gv == PL_argvgv && sigil == '@')
            push_value(aTHX_ r, s, v->own, of_type(STR), FALSE);
        if (v->gv == PL_envgv && sigil == '%') {
            (void)now_many(r, v->own);
            put_pair(aTHX_ r, s, v->own, of_type(STR), of_type(STR), FALSE);
        }
    }
    if (!r->gave_up)
        load(aTHX_ r, s);
    /* a reference or another name for @ARGV */
    if (PL_argvgv && GvAV(PL_argvgv)) {
        const SV *sv = (SV *)GvAV(PL_argvgv);
        SV **known = hv_fetch(r->data_at, (const char *)&sv, sizeof(sv), 0);
        if (known && SvUVX(*known) && !r->gave_up)
            push_value(aTHX_ r, s, (atom)SvUVX(*known), of_type(STR), FALSE);
    }
}

/* All that a value ever led to. */
static set_t
refs_in(pTHX_ rhei *r, const node *n)
{
    if (!n)
        return 0;
    if (n->bit)
        return both(aTHX_ r, refs_in(aTHX_ r, n->kid[0]),
                    refs_in(aTHX_ r, n->kid[1]));
    return r->atoms[n->key].kind == CELL
               ? texts_only(aTHX_ r, ((const leaf *)n)->v.set, FALSE)
               : 0;
}

/* A sub that nothing calls, or an END block: from all that anything ever has,
 * and with any arguments. */
static items
construct(pTHX_ rhei *r, state *s, op_t *o, HV *stash, items args);

/* The state that code finds which may run at any time. */
static state
any_time(pTHX_ rhei *r, const sub_t *sub)
{
    state s;
    int i;
    value_t any = of_type(ANY);
    Zero(&s, 1, state);
    edit_map(aTHX_ r);
    for (i = 0; i < (int)r->cap_ever; i++)
        if (r->ever[i])
            s.map = with_leaf(aTHX_ r, s.map, r->ever[i]);
    r->edits = NULL;
    /* what comes from outside may be what the program once gave away */
    any.set = refs_in(aTHX_ r, s.map);
    if (any.set)
        any.type |= REF_;
    mark_taken(r, any.set);
    put_value(aTHX_ r, &s, WORLD,
              join(aTHX_ r, content(aTHX_ r, &s, WORLD), any));
    { /* a variable of a call that is over is gone, unless something leads to
         it */
        new_walk(r);
        walk_set(aTHX_ r, &s, content(aTHX_ r, &s, WORLD).set);
        for (i = 0; i < r->nvars; i++)
            if (!r->vars[i].in_one && i != r->args)
                walk_set(aTHX_ r, &s, name_now(r, &s, r->vars[i].key));
        for (i = 0; i < r->nvars; i++)
            if (r->vars[i].in_one && !r->vars[i].stays) {
                const atom own = r->vars[i].own, old = older(aTHX_ r, own);
                s.map = without_leaf(aTHX_ r, s.map, r->vars[i].key);
                if (r->seen[own] != r->epoch)
                    lose_leaf(aTHX_ r, &s, own);
                if (old >= r->seen_size || r->seen[old] != r->epoch)
                    lose_leaf(aTHX_ r, &s, old);
            }
    }
    /* it is empty as long as its `my` has not run */
    for (i = 0; i < r->nvars; i++)
        if (r->vars[i].stays && r->vars[i].in_one) {
            const atom own = r->vars[i].own, key = r->vars[i].key;
            const leaf *l = leaf_at(r, &s, own);
            leaf *empty = new_leaf(aTHX_ r, NULL, own);
            if (r->atoms[own].kind == CELL)
                empty->v = of_type(UNSET);
            else
                empty->shape = new_shape(aTHX_ r, 0);
            s.map = with_leaf(aTHX_ r, s.map,
                              l ? meet_leaves(aTHX_ r, l, empty) : empty);
            put_name(aTHX_ r, &s, key,
                     both(aTHX_ r, name_now(r, &s, key), just(aTHX_ r, own)));
        }
    put_name(aTHX_ r, &s, MATCHED,
             both(aTHX_ r, name_now(r, &s, MATCHED),
                  both(aTHX_ r, just(aTHX_ r, ABSENT), just(aTHX_ r, WORLD))));
    for (i = 0; i < sub->nowns; i++)
        if (!r->vars[sub->owns[i]].stays)
            put_name(aTHX_ r, &s, r->vars[sub->owns[i]].key, 0);
    return s;
}

/* For a sub that is read apart: what there was before it is still there, but
 * it may have any value. */
static state
unknown_state(pTHX_ rhei *r, const sub_t *sub)
{
    state s;
    int i;
    Zero(&s, 1, state);
    s.map = r->outside;
    put_value(aTHX_ r, &s, WORLD, of_type(ANY));
    for (i = 0; i < sub->nsees; i++) {
        const var_t *v = &r->vars[sub->sees[i]];
        if (!name_now(r, &s, v->key)) {
            if (!leaf_at(r, &s, v->own))
                make(aTHX_ r, &s, v->own);
            if (r->atoms[v->own].kind == CELL)
                put_value(aTHX_ r, &s, v->own, of_type(ANY));
            put_name(aTHX_ r, &s, v->key, just(aTHX_ r, v->own));
        }
    }
    return s;
}

static void
read_loose(pTHX_ rhei *r, sub_t *sub)
{
    state s = r->apart ? unknown_state(aTHX_ r, sub) : any_time(aTHX_ r, sub);
    items args = any_number(aTHX_ r, entry_of(content(aTHX_ r, &s, WORLD)));
    sub->any_want = TRUE;
    r->here = sub;
    r->line = sub->line;
    r->file = sub->file;
    /* an object that something outside made: the same one for all the methods
     * of its class, or each would have all the fields again */
    if (sub->is_method) {
        state *before;
        const sub_t *one;
        pin p;
        items object;
        HOLD(r, p, &args, 1);
        for (one = r->subs; !one->is_method || one->stash != sub->stash;
             one = one->next)
            NOOP;
        before = copy_state(aTHX_ r, &s);
        object = construct(aTHX_ r, &s, one->tree, sub->stash, args);
        LET_GO(r, p);
        if (sub->is_inner || s.dead || r->gave_up)
            return;
        /* and anything may have run since */
        {
            state *now = copy_state(aTHX_ r, &s);
            meet(aTHX_ r, &now, before);
            s = *now;
        }
        /* or any that there is */
        object =
            one_value(aTHX_ r, with_type(aTHX_ r, object.first->e.v, WILD));
        append(&object, args);
        args = object;
    }
    if (sub->stash && strEQ(SvPVX(sub->name), "AUTOLOAD"))
        set_autoload(aTHX_ r, &s, sub->stash, NULL, TRUE);
    r->is_loose = TRUE;
    call_sub(aTHX_ r, &s, code_of(aTHX_ r, sub), &args, sub->tree, G_LIST);
    r->is_loose = FALSE;
}

/* -- code that perl calls at any time. What it writes joins each write of the
 * program to the same place, and the state that the program starts with. So
 * the program is read again when there is more of it. */

static const node *
with_all_late(pTHX_ rhei *r, const node *n)
{
    U32 i;
    edit_map(aTHX_ r);
    for (i = 0; i < r->cap_late; i++)
        if (r->late[i]) {
            const leaf *l = find(n, i);
            n = with_leaf(aTHX_ r, n, l ? with_late(aTHX_ r, l) : r->late[i]);
        }
    r->edits = NULL;
    return n;
}

/* When perl ends, it takes each object from all that have it, so another one
 * that goes later finds undef there. */
static const node *
without_objects(pTHX_ rhei *r, const node *n)
{
    atom key;
    for (key = 0; key < r->natoms; key++) {
        const leaf *l =
            r->atoms[key].kind == CELL && key != WORLD ? find(n, key) : NULL;
        bool some = FALSE;
        U32 i;
        atom a;
        if (!l || l->v.type & UNDEF)
            continue;
        EACH (r, l->v.set, i, a)
            if (r->atoms[a].kind != TEXT) {
                const leaf *of = find(n, a);
                if (of && of->classes)
                    some = TRUE;
            }
        if (some) {
            leaf *new = TAKE(&r->scratch, 1, leaf);
            *new = *l;
            new->v = with_type(aTHX_ r, l->v, UNDEF);
            n = with_leaf(aTHX_ r, n, new);
        }
    }
    return n;
}

/* What such code made is one of many. */
static void
all_many(rhei *r)
{
    atom a;
    for (a = KEPT + 1; a < r->cap_late && a < r->natoms; a++) {
        atom_t *it = &r->atoms[a];
        if (!r->late[a] || it->kind == NAME || it->many
            || (it->how == BY_OP && !it->made_late))
            continue;
        if (it->how == BY_OP || (it->how == BY_PART && r->atoms[it->a].many)
            || (it->how == BY_VAR && r->vars[it->a].of_sub))
            r->late_grew = now_many(r, a) && news(r);
    }
}

/* An object on its way out: a thing of its own, as no other code has it any
 * more. Its parts are those of the things that it may be. */
static atom
last_of(pTHX_ rhei *r, state *s, const call_by_perl *c, atom a)
{
    const atom object =
        atom_by(aTHX_ r, BY_OP, r->atoms[a].kind, PTR2UV(c->sub->tree), 0);
    const leaf *of = leaf_at(r, s, a), *old = leaf_at(r, s, object);
    leaf *l;
    U32 i, k;
    if (!of)
        return ABSENT;
    r->atoms[object].taken = now_many(r, object);
    l = new_leaf(aTHX_ r, NULL, object);
    *l = *of;
    l->node.key = object;
    l->classes = without(aTHX_ r, of->classes, ABSENT);
    if (of->shape) {
        shape *to = new_shape(aTHX_ r, of->shape->n);
        for (i = 0; i <= of->shape->n; i++) {
            const set_t from =
                i < of->shape->n ? of->shape->at[i].cells : of->shape->rest;
            set_t cells = 0;
            atom b;
            EACH (r, from, k, b) {
                const atom part = r->atoms[b].how == BY_PART
                                          && r->atoms[b].a == a
                                          && !r->atoms[b].taken
                                      ? atom_by(aTHX_ r, BY_PART, CELL, object,
                                                r->atoms[b].b)
                                      : b;
                if (part != b) {
                    const leaf *had = leaf_at(r, s, b),
                               *has = leaf_at(r, s, part);
                    leaf *cell = new_leaf(aTHX_ r, NULL, part);
                    cell->v = had ? had->v : of_type(UNDEF);
                    s->map = with_leaf(aTHX_ r, s->map,
                                       has ? meet_leaves(aTHX_ r, has, cell)
                                           : cell);
                    note_late(aTHX_ r, leaf_at(r, s, part));
                }
                cells = both(aTHX_ r, cells, just(aTHX_ r, part));
            }
            if (i < of->shape->n) {
                to->at[i].part = of->shape->at[i].part;
                to->at[i].cells = cells;
            }
            else
                to->rest = cells;
        }
        l->shape = to;
    }
    s->map =
        with_leaf(aTHX_ r, s->map, old ? meet_leaves(aTHX_ r, old, l) : l);
    note_late(aTHX_ r, leaf_at(r, s, object)); /* the sub may keep it */
    return object;
}

/* -- what no state needs any more goes, between two readings */

static void *
moved(pTHX_ rhei *r, PTR_TBL_t *at, const void *old, size_t size)
{
    void *new = take(aTHX_ &r->scratch, size);
    Copy(old, new, size, char);
    ptr_table_store(at, old, new);
    return new;
}

static const node *
move_map(pTHX_ rhei *r, PTR_TBL_t *at, const node *n)
{
    void *there = n ? ptr_table_fetch(at, n) : NULL;
    if (!n || there)
        return (const node *)there;
    if (n->bit) {
        node *to = (node *)moved(aTHX_ r, at, n, sizeof(node));
        to->kid[0] = move_map(aTHX_ r, at, n->kid[0]);
        to->kid[1] = move_map(aTHX_ r, at, n->kid[1]);
        return to;
    }
    else {
        leaf *to = (leaf *)moved(aTHX_ r, at, n, sizeof(leaf));
        const shape *h = to->shape;
        if (h) {
            to->shape = (const shape *)ptr_table_fetch(at, h);
            if (!to->shape)
                to->shape = (const shape *)moved(
                    aTHX_ r, at, h, sizeof(shape) + h->n * sizeof(part_t));
        }
        return &to->node;
    }
}

static undo *
move_undo(pTHX_ rhei *r, PTR_TBL_t *at, const undo *u)
{
    undo *to = u ? (undo *)ptr_table_fetch(at, u) : NULL;
    if (u && !to) {
        to = (undo *)moved(aTHX_ r, at, u, sizeof(undo));
        to->next = move_undo(aTHX_ r, at, u->next);
    }
    return to;
}

static void
move_state(pTHX_ rhei *r, PTR_TBL_t *at, state *s)
{
    s->map = move_map(aTHX_ r, at, s->map);
    s->undo = move_undo(aTHX_ r, at, s->undo);
    s->facts = NULL; /* (only to know less) */
}

static state *
new_place(pTHX_ rhei *r, PTR_TBL_t *at, const state *s)
{
    state *to;
    if (!s)
        return NULL;
    to = copy_state(aTHX_ r, s);
    move_state(aTHX_ r, at, to);
    return to;
}

static void
drop_summaries(rhei *r)
{
    sub_t *sub;
    for (sub = r->subs; sub; sub = sub->next) {
        sub->told = NULL;
        sub->ntold = 0;
    }
    r->telling = NULL;
}

/* No reading is open. now: a state that is still wanted, or NULL. */
static void
sweep(pTHX_ rhei *r, state *now)
{
    chunk *old = r->scratch;
    PTR_TBL_t *at;
    file *f;
    sub_t *sub;
    run *of;
    U32 i;
    if (r->gave_up || !old || old->all <= r->had_scratch + MOST_DEAD)
        return;
    at = ptr_table_new();
    r->scratch = NULL;
    drop_summaries(r);
    r->begin = move_map(aTHX_ r, at, r->begin);
    r->start = move_map(aTHX_ r, at, r->start);
    for (f = r->files; f; f = f->next) {
        f->before = move_map(aTHX_ r, at, f->before);
        f->after = move_map(aTHX_ r, at, f->after);
    }
    r->begin_top = r->scratch;
    r->begin_used = r->scratch ? r->scratch->used : 0;
    if (now)
        move_state(aTHX_ r, at, now);
    for (i = 0; i < r->cap_ever; i++)
        r->ever[i] = (const leaf *)move_map(aTHX_ r, at, &r->ever[i]->node);
    for (i = 0; i < r->cap_late; i++)
        r->late[i] = (const leaf *)move_map(aTHX_ r, at, &r->late[i]->node);
    for (sub = r->subs; sub; sub = sub->next)
        for (of = sub->shared; of; of = of->up) {
            /* (its frame has nothing else, as no reading of it is open) */
            move_state(aTHX_ r, at, of->in);
            of->f.out = new_place(aTHX_ r, at, of->f.out);
            of->f.dies = new_place(aTHX_ r, at, of->f.dies);
            if (of->f.list)
                of->f.list =
                    (list_t *)moved(aTHX_ r, at, of->f.list, sizeof(list_t));
            of->f.died_with = NULL;
            of->f.died_at = NULL;
            of->pins = NULL;
        }
    ptr_table_free(at);
    give_back(&old);
    r->had_scratch = r->scratch ? r->scratch->all : 0;
}

static void
read_late(pTHX_ rhei *r, sub_t *sub, value_t arg, const call_by_perl *c)
{
    state s = any_time(aTHX_ r, sub);
    items args;
    frame f;
    if (c) {
        const set_t things = blur(aTHX_ r, c->things);
        set_t objects = 0;
        U32 i;
        atom a;
        EACH (r, things, i, a)
            objects = both(aTHX_ r, objects,
                           just(aTHX_ r, last_of(aTHX_ r, &s, c, a)));
        arg = refs_to(aTHX_ r, objects);
        r->dying = both(aTHX_ r, objects, c->things);
        if (c->any)
            arg = with_type(aTHX_ r, arg, WILD);
    }
    args = one_value(aTHX_ r, arg);
    s.map = without_objects(aTHX_ r, s.map);
    Zero(&f, 1, frame);
    f.kind = EVAL;
    sub->any_want = r->is_late = r->is_loose = TRUE;
    r->here = sub;
    r->line = sub->line;
    r->file = sub->file;
    r->frame = &f;
    r->catching++;
    if (c && c->as)
        set_autoload(aTHX_ r, &s, sub->stash, SvCUR(c->as) ? c->as : NULL,
                     TRUE);
    call_sub(aTHX_ r, &s, code_of(aTHX_ r, sub), &args, sub->tree, G_LIST);
    r->catching--;
    r->frame = NULL;
    r->is_late = r->is_loose = FALSE;
    r->dying = 0;
    if (f.dies && !c && !r->may_end)
        r->may_end = r->late_grew = news(r);
    all_many(r);
    (void)keep_cause(aTHX_ r);
    sweep(aTHX_ r, NULL);
}

/* A handler in %SIG, by its name or a reference. */
static void
read_handlers(pTHX_ rhei *r, value_t v, value_t arg)
{
    U32 i;
    atom a;
    set_t texts, subs;
    const value_t refs = limit(aTHX_ r, v, REFS);
    r->line = r->vars[r->sig_var].line;
    r->file = NULL;
    if (refs.type & WILD || v.type & (GLOB | DUAL)) {
        give_up(aTHX_ r, "a handler in %%SIG that is not known");
        return;
    }
    subs = texts_only(aTHX_ r, v.set, FALSE);
    EACH (r, subs, i, a) {
        if (r->atoms[a].kind != CODE) {
            give_up(aTHX_ r, "a handler in %%SIG that is no sub");
            return;
        }
        read_late(aTHX_ r, r->sub_at[r->atoms[a].b], arg, NULL);
        if (r->gave_up)
            return;
    }
    v = limit(aTHX_ r, v, ~(type_t)(REFS | UNDEFS));
    if (!v.type)
        return;
    if (!known_texts(aTHX_ r, v, &texts)) {
        give_up(aTHX_ r, "a handler in %%SIG whose name is not known");
        return;
    }
    EACH (r, texts, i, a) {
        SV *name = r->atoms[a].text;
        const char *at = SvPV_nolen(name);
        CV *cv;
        if (!SvCUR(name) || text_is(aTHX_ name, "IGNORE")
            || text_is(aTHX_ name, "DEFAULT"))
            continue;
        /* (perl looks in main:: too) */
        cv = get_cvn_flags(at, SvCUR(name), SvUTF8(name));
        {
            const int var = slot_of(aTHX_ r, gv_fetchsv(name, 0, SVt_PV), '&');
            const atom key = var < 0 ? 0 : r->vars[var].key;
            if (key && key < r->cap_ever && r->ever[key]
                && r->ever[key]->v.set != r->vars[var].first) {
                give_up(aTHX_ r, "a handler in %%SIG that is not known");
                return;
            }
        }
        if (!cv || (!CvROOT(cv) && !CvISXSUB(cv)))
            continue;
        if (!find_sub(r, cv)) {
            give_up(aTHX_ r, "a handler in %%SIG that cannot be read, %s", at);
            return;
        }
        read_late(aTHX_ r, find_sub(r, cv), arg, NULL);
        if (r->gave_up)
            return;
    }
}

/* %SIG, as it ever was, or NULL. */
static const shape *
handlers_now(const rhei *r)
{
    return r->sig && r->sig < r->cap_ever && r->ever[r->sig]
               ? r->ever[r->sig]->shape
               : NULL;
}

static void
read_all_late(pTHX_ rhei *r)
{
    call_by_perl *c;
    U32 i, k;
    atom a;
    for (c = r->calls; c && !r->gave_up; c = c->next)
        read_late(aTHX_ r, c->sub, NOTHING_YET, c);
    /* (each reading may move it, or add to it) */
    for (i = 0; handlers_now(r) && i <= handlers_now(r)->n && !r->gave_up;
         i++) {
        const shape *h = handlers_now(r);
        const set_t cells = i < h->n ? h->at[i].cells : h->rest;
        SV *key = i < h->n ? r->atoms[h->at[i].part].text : NULL;
        value_t arg = of_type(STR);
        if (!key || text_is(aTHX_ key, "__WARN__")
            || text_is(aTHX_ key, "__DIE__"))
            arg = join(aTHX_ r, arg, r->thrown);
        EACH (r, cells, k, a)
            if (a != ABSENT && a < r->cap_ever && r->ever[a] && !r->gave_up)
                read_handlers(aTHX_ r, r->ever[a]->v, arg);
    }
}

/* An @ISA that gets a class which overloads operators, when the program runs:
 * then no operator on an object was read right. */
static void
find_overloads(pTHX_ rhei *r)
{
    int v;
    U32 i, k, n, j;
    atom a, c, t;
    for (v = 0; v < r->nvars && !r->gave_up; v++) {
        GV *gv = r->vars[v].gv;
        const leaf *l =
            r->vars[v].key < r->cap_ever ? r->ever[r->vars[v].key] : NULL;
        if (!gv || !l || !r->vars[v].reached || r->vars[v].name[0] != '@'
            || strNE(GvNAME(gv), "ISA") || !GvSTASH(gv) || Gv_AMG(GvSTASH(gv)))
            continue;
        EACH (r, l->v.set, i, a) {
            const shape *all =
                a < r->cap_ever && r->ever[a] ? r->ever[a]->shape : NULL;
            for (k = 0; all && k <= all->n; k++)
                EACH (r, k < all->n ? all->at[k].cells : all->rest, n, c) {
                    if (c >= r->cap_ever || !r->ever[c])
                        continue;
                    EACH (r, r->ever[c]->v.set, j, t)
                        if (r->atoms[t].kind == TEXT) {
                            HV *stash = gv_stashsv(r->atoms[t].text, 0);
                            if (stash && Gv_AMG(stash)) {
                                give_up(aTHX_ r,
                                        "%s, which gets %s, a class that "
                                        "overloads operators",
                                        r->vars[v].name, HvNAME(stash));
                                return;
                            }
                        }
                }
        }
    }
}

/* UNITCHECK, CHECK or INIT blocks that perl has not run yet. */
static void
run_blocks(pTHX_ rhei *r, state *s, AV *blocks)
{
    SSize_t i;
    for (i = 0; blocks && i <= av_top_index(blocks) && !r->gave_up && !s->dead;
         i++) {
        sub_t *sub = find_sub(r, (CV *)AvARRAY(blocks)[i]);
        const items none = NOTHING;
        if (!sub)
            continue;
        r->here = sub;
        r->line = sub->line;
        r->file = sub->file;
        call_sub(aTHX_ r, s, code_of(aTHX_ r, sub), &none, sub->tree, G_VOID);
        (void)keep_cause(aTHX_ r);
    }
}

static void
read_all_shared(pTHX_ rhei *r, bool all)
{
    run *of;
    int i;
    /* those that call others mostly come after them. What they get back waits
     * for the next time, as more may come by then */
    for (i = r->nsubs - 1; i >= 0; i--) {
        sub_t *sub = r->sub_at[i];
        for (of = sub->shared; of; of = of->up)
            if (all || is_stale(r, of)) {
                read_shared(aTHX_ r, sub, of);
                sweep(aTHX_ r, NULL);
            }
    }
}

static void
drop_shared(sub_t *sub)
{
    run *of;
    for (of = sub->shared; of; of = of->up) {
        Safefree(of->written);
        Safefree(of->is_written);
    }
    sub->shared = NULL;
}

static void
drop_runs(rhei *r)
{
    sub_t *sub;
    for (sub = r->subs; sub; sub = sub->next)
        drop_shared(sub);
    drop_summaries(r);
}

/* A limit for one sub or statement is no cause: the pieces of it come next. */
static void
next_part(pTHX_ rhei *r, chunk *top, size_t used)
{
    if (!keep_cause(aTHX_ r) && r->gave_up) {
        SvREFCNT_dec(r->gave_up);
        r->gave_up = NULL;
    }
    drop_runs(r); /* their states go now */
    r->unseen->times = 0;
    roll_back(r, top, used);
    r->over = r->is_loose = r->is_late = r->share = r->is_crowd = r->widen
        = FALSE;
    r->had_scratch = top ? top->all : 0;
    r->had_memory = r->memory ? r->memory->all : 0;
    r->had_work = r->work;
    r->frame = NULL;
    r->pins = NULL;
    r->enters = NULL;
    r->writer = NULL;
    r->caller = NULL;
    r->written = NULL;
    r->raw = NULL;
    r->label = NULL;
    r->depth = r->leaving = r->catching = 0;
}

/* The statements in it that were not read with the whole of their sub, and
 * what comes after && and the like. */
static void
read_pieces(pTHX_ rhei *r, sub_t *sub, op_t *o, chunk *top, size_t used)
{
    op_t *k;
    bool is_next = FALSE;
    const bool is_assign = o->type == OP_ANDASSIGN || o->type == OP_ORASSIGN
                           || o->type == OP_DORASSIGN;
    const bool is_branch = is_assign || o->type == OP_AND || o->type == OP_OR
                           || o->type == OP_DOR || o->type == OP_COND_EXPR
                           || o->type == OP_ONCE;
    for (k = o->first; k; k = k->sibling) {
        const bool is_part =
            k->type == OP_ENTER || k->type == OP_UNSTACK || k->type == OP_NULL
            || k->type == OP_ENTERITER || k->type == OP_ITER
            || k->type == OP_RANGE
            || k->type == OP_FLOP; /* no expression by itself */
        /* only what it assigns stands there */
        op_t *const one = is_assign && k->type == OP_SASSIGN ? k->first : k;
        if (one && !one->came && !is_part
            && (is_next || (is_branch && k != o->first))) {
            state s = unknown_state(aTHX_ r, sub);
            frame f;
            int i;
            for (i = 0; i < sub->nowns; i++) {
                const var_t *v = &r->vars[sub->owns[i]];
                make(aTHX_ r, &s, v->own);
                if (r->atoms[v->own].kind == CELL)
                    put_value(aTHX_ r, &s, v->own, of_type(ANY));
                put_name(aTHX_ r, &s, v->key, just(aTHX_ r, v->own));
            }
            Zero(&f, 1, frame);
            f.kind = EVAL;
            r->here = sub;
            r->want = G_LIST;
            r->frame = &f;
            r->catching = 1;
            r->in_pieces = TRUE;
            (void)op(aTHX_ r, &s, one);
            r->in_pieces = FALSE;
            next_part(aTHX_ r, top, used);
        }
        is_next = IS_STATEMENT(k);
        read_pieces(aTHX_ r, sub, k, top, used);
    }
}

/* A limit was reached, and all the causes are wanted. So each sub is read once
 * more, by itself: its calls are not followed, and what comes from outside may
 * be anything. That takes little, and comes to all the code that there is. */
static void
read_apart(pTHX_ rhei *r, const node *outside, chunk *top, size_t used)
{
    sub_t *sub;
    if (r->gave_up)
        av_push(r->causes, r->gave_up);
    r->gave_up = NULL;
    r->outside = outside;
    r->apart = TRUE;
    r->cap_ever = r->cap_late = 0; /* their memory goes now */
    next_part(aTHX_ r, top, used);
    drop_runs(r);
    for (sub = r->subs; sub; sub = sub->next) {
        sub->run = NULL;
        sub->times = 0;
        sub->is_done = FALSE;
    }
    for (sub = r->subs; sub; sub = sub->next) {
        if (sub->is_c || sub->cannot || !sub->tree)
            continue;
        if (sub->is_main) {
            state s = unknown_state(aTHX_ r, sub);
            (void)read_sub(aTHX_ r, &s, sub, G_VOID);
        }
        else
            read_loose(aTHX_ r, sub);
        sub->run = NULL;
        next_part(aTHX_ r, top, used);
        read_pieces(aTHX_ r, sub, sub->tree, top, used);
    }
}

/* The subs that nothing has called are read in this order: those that no other
 * calls by name, closures of what was read, the others, and other closures. A
 * closure of a sub that was not read would find its variables empty. */
static bool
has_turn(pTHX_ rhei *r, const sub_t *sub, int pass)
{
    const bool is_closure =
        !SvCUR(sub->name) || strEQ(SvPVX(sub->name), "__ANON__");
    const sub_t *in;
    if (sub->is_loose)
        return TRUE;
    if (!is_closure)
        return pass == 0 ? !sub->is_named : pass >= 2 && !sub->was_read;
    in = sub->cv ? find_sub(r, CvOUTSIDE(sub->cv)) : NULL;
    return pass == 3 || (pass == 1 && (!in || in->was_read || in->is_main));
}

/* What op() may use of the stack of C. The rest is for what it calls. */
static size_t
room_on_stack(void)
{
    size_t all = 1024 * 1024; /* (the least that a system gives) */
#ifdef RLIMIT_STACK
    struct rlimit is;
    if (!getrlimit(RLIMIT_STACK, &is))
        all = is.rlim_cur == RLIM_INFINITY || is.rlim_cur > 64 * 1024 * 1024
                  ? 64 * 1024 * 1024
                  : (size_t)is.rlim_cur;
#endif
    return all / 4 * 3;
}

static void
follow(pTHX_ rhei *r)
{
    state s;
    sub_t *sub;
    int i, pass;
    bool is_later = FALSE;
    file *f;
    r->stack_at = (const char *)&r;
    r->stack_room = room_on_stack();
    Zero(&s, 1, state);
    sub = r->unseen = TAKE(&r->memory, 1, sub_t);
    sub->is_c = sub->is_module = sub->reached = TRUE;
    sub->name = sub->full = keep_text(aTHX_ r, newSVpvs("(unseen)"));
    sub->tree = TAKE(&r->memory, 1, op_t);
    sub->tree->type = OP_LEAVESUB;
    sub->tree->var = -1;
    add_sub(r, sub);
    r->sub_at = TAKE(&r->memory, r->nsubs + 1, sub_t *);
    for (sub = r->subs; sub; sub = sub->next)
        r->sub_at[sub->index] = sub;
    for (sub = r->subs; sub; sub = sub->next)
        for (i = 0; i < sub->nsees; i++)
            r->vars[sub->sees[i]].seen = TRUE;
    for (sub = r->subs; sub; sub = sub->next)
        for (i = 0; i < sub->nowns; i++) {
            var_t *v = &r->vars[sub->owns[i]];
            if (v->owner)
                v->seen = TRUE; /* (as if) */
            v->owner = sub->index + 1;
        }
    /* (the first of them has the most to say) */
    for (f = r->files; f; f = f->next)
        s.map = with_more(aTHX_ r, s.map, f->before);
    s.map = with_more(aTHX_ r, s.map, memory_now(aTHX_ r));
    for (f = r->files; f; f = f->next) {
        make(aTHX_ r, &s, at_op(aTHX_ r, &f->flag, CELL, 0));
        put_value(aTHX_ r, &s, at_op(aTHX_ r, &f->flag, CELL, 0),
                  of_type(FALSE_));
        make(aTHX_ r, &s, at_op(aTHX_ r, &f->loaded, CELL, 0));
        put_value(aTHX_ r, &s, at_op(aTHX_ r, &f->loaded, CELL, 0),
                  of_type(FALSE_));
    }
    if (r->gave_up)
        return;
    r->following = TRUE;
    r->start = s.map;
    for (sub = r->subs; sub; sub = sub->next)
        if (!sub->is_main)
            for (i = 0; i < sub->nowns; i++)
                r->vars[sub->owns[i]].in_one = r->vars[sub->owns[i]].of_sub =
                    TRUE;
    for (sub = r->subs; sub; sub = sub->next)
        for (i = 0; i < sub->nsees; i++)
            r->vars[sub->sees[i]].in_one = FALSE;
    for (i = 0; i < r->nvars; i++)
        if (r->vars[i].is_state && r->vars[i].reached
            && r->vars[i].name[0] != '&' && !name_now(r, &s, r->vars[i].key)) {
            r->atoms[r->vars[i].own].taken = TRUE;
            make(aTHX_ r, &s, r->vars[i].own);
            put_name(aTHX_ r, &s, r->vars[i].key,
                     just(aTHX_ r, r->vars[i].own));
        }
    for (sub = r->subs; sub; sub = sub->next) {
        look_through(aTHX_ r, &s, sub, sub->tree, FALSE);
        if (sub->tree->type != OP_LEAVESUB && sub->tree->type != OP_LEAVE) {
            r->line = sub->line;
            r->file = sub->file;
            no_rule(aTHX_ r, sub->tree);
            if (keep_cause(aTHX_ r))
                sub->tree->type = OP_LEAVESUB;
        }
        if (sub->is_method && HvSTASH_IS_CLASS(sub->stash)) {
            const struct xpvhv_aux *aux = HvAUX(sub->stash);
            AV *blocks = aux->xhv_class_adjust_blocks;
            sub->is_inner = find_sub(r, aux->xhv_class_initfields_cv) == sub;
            for (i = 0; blocks && i < (int)av_count(blocks); i++)
                if (find_sub(r, (CV *)AvARRAY(blocks)[i]) == sub)
                    sub->is_inner = TRUE;
        }
        if (sub->is_main
            || (!sub->is_inner
                && (!SvCUR(sub->name) || strEQ(SvPVX(sub->name), "__ANON__"))))
            continue;
        /* a named sub is made once, with the first of each variable */
        for (i = 0; i < sub->nsees; i++) {
            const var_t *v = &r->vars[sub->sees[i]];
            set_t to = name_now(r, &s, v->key);
            if (!to) {
                if (!leaf_at(r, &s, v->own))
                    make(aTHX_ r, &s, v->own);
                to = just(aTHX_ r, v->own);
            }
            mark_taken(r, to);
            put_name(aTHX_ r, &s, v->key, to);
            put_name(aTHX_ r, &s,
                     atom_by(aTHX_ r, BY_PART, NAME, code_of(aTHX_ r, sub),
                             sub->sees[i]),
                     to);
        }
    }
    r->begin = s.map;
    r->begin_top = r->scratch;
    r->begin_used = r->scratch ? r->scratch->used : 0;
    /* (all the causes are wanted) */
    if (r->ndata > MOST_DATA)
        r->over = TRUE;
    if (!r->over)
        do {
            bool all = FALSE, is_last = FALSE;
            r->late_grew = FALSE;
            do {
                state now;
                Zero(&now, 1, state);
                now.map = r->begin;
                r->shared_grew = r->late_grew = FALSE;
                now.map = with_all_late(aTHX_ r, now.map);
                run_blocks(aTHX_ r, &now, PL_unitcheckav);
                run_blocks(aTHX_ r, &now, PL_checkav);
                run_blocks(aTHX_ r, &now, PL_initav);
                for (sub = r->subs; sub && !r->gave_up; sub = sub->next)
                    if (sub->is_main) {
                        state its = now;
                        read_sub(aTHX_ r, &its, sub, G_VOID);
                        (void)keep_cause(aTHX_ r);
                        sweep(aTHX_ r, &now);
                    }
                read_all_late(aTHX_ r);
                read_all_shared(aTHX_ r, FALSE);
                (void)keep_cause(aTHX_ r);
            } while ((r->shared_grew || r->late_grew) && !r->gave_up);
            /* (later all of them were read, also those that it never calls) */
            for (sub = r->subs; sub && !is_later; sub = sub->next)
                sub->is_done =
                    sub->is_phase
                    || (sub->was_read && !sub->is_loose && !sub->is_main
                        && strNE(SvPVX(sub->name), "END"));
            is_later = TRUE;
            for (pass = 0; pass < 4; pass++)
                do {
                    all = is_last && !r->ever_grew && !r->shared_grew;
                    r->ever_grew = r->shared_grew = FALSE;
                    for (sub = r->subs; sub && !r->gave_up; sub = sub->next)
                        if (!sub->is_main && !sub->is_done && !sub->is_module
                            && has_turn(aTHX_ r, sub, pass)) {
                            sub->is_loose = TRUE;
                            read_loose(aTHX_ r, sub);
                            (void)keep_cause(aTHX_ r);
                            sweep(aTHX_ r, NULL);
                        }
                    read_all_late(aTHX_ r);
                    read_all_shared(aTHX_ r, all);
                    (void)keep_cause(aTHX_ r);
                    /* the last time, all of them give nothing new */
                    is_last = pass == 3 && !r->late_grew;
                } while ((r->ever_grew || r->shared_grew
                          || (is_last && !all))
                         && !r->gave_up);
        } while (r->late_grew && !r->gave_up);
    /* another turn comes, with more files */
    if (r->wanted && av_count(r->wanted))
        return;
    if (r->over && r->causes)
        read_apart(aTHX_ r, r->begin, r->begin_top, r->begin_used);
    else
        find_overloads(aTHX_ r);
    r->is_late = FALSE;
    if (PerlEnv_getenv("RHEI_SUMMARIES"))
        PerlIO_printf(PerlIO_stderr(), "summaries: %u made, %u held\n",
                      (unsigned)r->nmade, (unsigned)r->nheld);
}

static const type_t WHYS[] = {UNDEFS, TEXTS, KNOWN};

/* ---- the call that is wrong
 *
 * What an operator reads is known from the reading of the program, for each
 * call of the sub apart (see note_read). Here it is found only which of these
 * reads are of an argument as it came. What is wrong with it is then said at
 * the call, and not in the sub. */

/* what is said at a call */
struct wrong {
    struct wrong *next;
    const op_t *by;
    type_t why;
    bool is_certain;
    U32 n;
    const sub_t *sub;
};

static bool
is_args(const rhei *r, const op_t *o)
{
    return o && o->var == r->args
           && (o->type == OP_RV2AV || o->type == OP_PADAV);
}

/* Does o, or an op under it, use @_ in a way that may change what is where?
 * shifts: also with a shift. */
static bool
moves_args(const rhei *r, const op_t *o, const op_t *up, bool shifts)
{
    const op_t *k;
    const bool is_read = !(o->flags & OPf_MOD) || o->private & OPpDEREF;
    if (o->type == OP_SHIFT && (!o->first || is_args(r, o->first)))
        return shifts;
    if (o->type == OP_GOTO || o->is_goto
        || (o->type == OP_ENTERSUB && !(o->flags & OPf_STACKED)))
        return TRUE;
    if (o->type == OP_AELEM && is_args(r, o->first))
        return !is_read || !o->first->sibling
               || moves_args(r, o->first->sibling, o, shifts);
    if (is_args(r, o))
        return !(up && up->type == OP_AASSIGN)
               && !((o->flags & OPf_WANT) == OPf_WANT_SCALAR && is_read
                    && !(o->flags & OPf_REF));
    for (k = o->first; k; k = k->sibling)
        if (moves_args(r, k, o->type == OP_NULL && o->was == OP_LIST ? up : o,
                       shifts))
            return TRUE;
    return FALSE;
}

/* The place of `$_[2]` in @_, or -1 */
static int
place_of(const rhei *r, const op_t *o)
{
    const op_t *i =
        o->type == OP_AELEM && is_args(r, o->first) ? o->first->sibling : NULL;
    const char *text;
    if (!i || i->type != OP_CONST || r->sets[i->constant.set].n != 1)
        return -1;
    text = SvPVX(r->atoms[r->sets[i->constant.set].at[0]].text);
    return isDIGIT(*text) ? atoi(text) : -1;
}

static void
gets_param(rhei *r, const op_t *to, int n)
{
    if (to->type == OP_PADSV && to->private & OPpLVAL_INTRO && to->var >= 0
        && !r->vars[to->var].seen && !r->vars[to->var].is_state)
        r->vars[to->var].param = n + 1;
}

/* Finds the variables that get an argument. at: how many a shift took so far,
 * or -1 if nobody knows. */
static void
find_params(rhei *r, op_t *o, int *at)
{
    op_t *k = o->first;
    int i;
    if (*at < 0)
        return;
    switch (o->type) {
    case OP_MULTIPARAM:
        for (i = 0; o->sig && i < (int)o->sig->n; i++)
            if (o->sig->vars[i] >= 0 && !r->vars[o->sig->vars[i]].seen)
                r->vars[o->sig->vars[i]].param = i + 1;
        return;
    case OP_AASSIGN: { /* my (...) = @_ */
        const op_t *from = k && k->type == OP_NULL && k->was == OP_LIST
                               ? k->first
                               : k,
                   *to = k ? k->sibling : NULL;
        if (from && from->type == OP_PUSHMARK)
            from = from->sibling;
        if (!is_args(r, from) || from->sibling || !to)
            break;
        if (to->type == OP_NULL && to->was == OP_LIST)
            to = to->first;
        for (i = *at; to; to = to->sibling) {
            if (to->type == OP_PUSHMARK)
                continue;
            if (to->type != OP_PADSV && to->type != OP_UNDEF)
                return;
            gets_param(r, to, i++);
        }
        return;
    }
    case OP_SASSIGN: /* my $x = shift, and = $_[0] */
        if (!k || !k->sibling)
            break;
        if (k->type == OP_SHIFT && (!k->first || is_args(r, k->first))) {
            gets_param(r, k->sibling, (*at)++);
            return;
        }
        if (place_of(r, k) >= 0) {
            gets_param(r, k->sibling, *at + place_of(r, k));
            return;
        }
        break;
    case OP_SHIFT:
        if (!k || is_args(r, k)) {
            o->param = ++*at;
            return;
        }
        break;
    case OP_AELEM:
        if (place_of(r, o) >= 0) {
            o->param = *at + place_of(r, o) + 1;
            return;
        }
        break;
    case OP_AND:
    case OP_OR:
    case OP_DOR:
    case OP_COND_EXPR:
    case OP_ANDASSIGN:
    case OP_ORASSIGN:
    case OP_DORASSIGN:
        if (!k)
            return;
        find_params(r, k, at);
        for (k = k->sibling; k; k = k->sibling) {
            int in = moves_args(r, k, o, TRUE) ? -1 : *at;
            find_params(r, k, &in);
            if (in < 0)
                *at = -1;
        }
        return;
    case OP_NULL:
    case OP_LINESEQ:
    case OP_SCOPE:
    case OP_LEAVE:
    case OP_LEAVESUB:
    case OP_RETURN:
        break;
    default: /* it may be a loop */
        if ((o->type == OP_LEAVELOOP || o->type == OP_GREPSTART
             || o->type == OP_MAPSTART || !k || is_args(r, o))
            && moves_args(r, o, NULL, TRUE)) {
            *at = -1;
            return;
        }
    }
    for (; k; k = k->sibling)
        find_params(r, k, at);
}

/* A variable that the sub writes itself, or tests for a default, is no longer
 * the argument. */
static void
drop_params(rhei *r, const op_t *o, const op_t *up)
{
    const op_t *k;
    if (o->var >= 0 && r->vars[o->var].param
        && ((o->type == OP_PADSV && o->flags & OPf_MOD
             && !(o->private & (OPpDEREF | OPpLVAL_INTRO))
             && !(up && up->type == OP_ENTERSUB))
            || (o->type == OP_PARAMTEST
                && o->private & (OPpARG_IF_UNDEF | OPpARG_IF_FALSE))
            || o->type == OP_ENTERITER))
        r->vars[o->var].param = 0;
    for (k = o->first; k; k = k->sibling)
        drop_params(r, k, o->type == OP_NULL && o->was == OP_LIST ? up : o);
}

static void
mark_reads(rhei *r, op_t *o, sub_t *sub, bool moves)
{
    op_t *k;
    if (o->type == OP_PADSV && o->var >= 0 && !(o->private & OPpLVAL_INTRO))
        o->param = r->vars[o->var].param;
    else if (moves)
        o->param = 0;
    if (o->param)
        o->param_of = sub;
    o->in = sub;
    for (k = o->first; k; k = k->sibling)
        mark_reads(r, k, sub, moves);
}

/* It may die here, also of a warning. */
static bool
may_fail(const rhei *r, const op_t *k)
{
    return k->taker && k->has & (k->bad | (r->may_stop ? k->may : NONE));
}

static bool
is_harmless(const rhei *r, const op_t *o)
{
    const op_t *k;
    if (may_fail(r, o))
        return FALSE;
    if (r->may_stop && o->type == OP_AASSIGN)
        return FALSE;
    switch (o->type) {
    case OP_SASSIGN:
        k = o->first ? o->first->sibling : NULL;
        /* an element may be read-only, or $_ in a foreach */
        if (!k
            || !(k->type == OP_PADSV
                 || (k->type == OP_RV2SV && k->var >= 0
                     && strNE(r->vars[k->var].name, "$_"))))
            return FALSE;
        break;
    case OP_AELEM:
    case OP_RV2AV:
    case OP_RV2HV:
    case OP_RV2SV:
    case OP_HELEM:
        if (o->flags & OPf_MOD && o->var < 0)
            return FALSE;
        break;
    case OP_AASSIGN:
    case OP_NULL:
    case OP_LINESEQ:
    case OP_SCOPE:
    case OP_LEAVE:
    case OP_ENTER:
    case OP_NEXTSTATE:
    case OP_DBSTATE:
    case OP_PUSHMARK:
    case OP_CONST:
    case OP_PADSV:
    case OP_PADAV:
    case OP_PADHV:
    case OP_LIST:
    case OP_GV:
    case OP_SHIFT:
    case OP_ADD:
    case OP_SUBTRACT:
    case OP_MULTIPLY:
    case OP_CONCAT:
    case OP_MULTICONCAT:
    case OP_STRINGIFY:
    case OP_EQ:
    case OP_NE:
    case OP_LT:
    case OP_GT:
    case OP_LE:
    case OP_GE:
    case OP_SEQ:
    case OP_SNE:
    case OP_LENGTH:
    case OP_UNDEF:
    case OP_DEFINED:
    case OP_REF:
    case OP_NOT:
    case OP_JOIN:
    case OP_MULTIPARAM:
    case OP_ARGCHECK:
    case OP_AND:
    case OP_OR:
    case OP_DOR:
    case OP_COND_EXPR:
        break;
    default:
        return FALSE;
    }
    for (k = o->first; k; k = k->sibling)
        if (!is_harmless(r, k))
            return FALSE;
    return TRUE;
}

/* Marks the ops whose operands are there whenever the sub runs, whatever it is
 * given. Only what is sure to be harmless may stand before. FALSE: it may not
 * come further. */
static bool
goes_on(const rhei *r, op_t *o)
{
    op_t *k = o->first;
    op_t alone = *o;
    bool fails = FALSE;
    switch (o->type) {
    case OP_LEAVELOOP:
    case OP_LEAVETRY:
    case OP_LEAVETRYCATCH:
    case OP_PUSHDEFER:
    case OP_GREPSTART:
    case OP_MAPSTART:
    case OP_ANYSTART:
    case OP_SORT:
    case OP_SUBST:
    case OP_SUBSTCONT:
    case OP_ONCE:
    case OP_PARAMTEST:
    case OP_ANONCODE:
        return FALSE;
    case OP_AND:
    case OP_OR:
    case OP_DOR:
    case OP_COND_EXPR:
    case OP_ANDASSIGN:
    case OP_ORASSIGN:
    case OP_DORASSIGN:
        if (k && (!goes_on(r, k) || may_fail(r, k)))
            return FALSE;
        o->is_sure = TRUE;
        for (k = k ? k->sibling : NULL; k; k = k->sibling)
            if (!is_harmless(r, k))
                return FALSE;
        return TRUE;
    default:
        break;
    }
    for (; k; k = k->sibling) {
        if (!goes_on(r, k))
            return FALSE;
        if (may_fail(r, k)) {
            fails = TRUE;
            if (k->taker != o)
                return FALSE;
        }
    }
    o->is_sure = TRUE;
    if (fails)
        return FALSE;
    if (o->type == OP_LEAVESUB || o->type == OP_NULL || o->type == OP_LINESEQ
        || o->type == OP_SCOPE || o->type == OP_LEAVE)
        return TRUE;
    /* (what is under it was looked at) */
    if (o->type != OP_SASSIGN)
        alone.first = NULL;
    alone.taker = NULL;
    return is_harmless(r, &alone);
}

/* The call gives the sub as many arguments as it takes. */
static bool
fits(const op_t *call, const sub_t *sub)
{
    const op_t *k;
    const signature_t *sig = NULL;
    for (k = sub->tree->first; k && !sig; k = k->first) {
        const op_t *in;
        for (in = k; in && !sig; in = in->sibling)
            if (in->type == OP_MULTIPARAM)
                sig = in->sig;
    }
    return !sig
           || (call->given != ~(U32)0 && call->given >= sig->least
               && (call->given <= sig->n || sig->slurpy == '@')
               && !sig->nnamed);
}

static const op_t *
argument(const op_t *call, U32 n)
{
    const op_t *k = call->first;
    if (k && k->type == OP_NULL && k->was == OP_LIST)
        k = k->first;
    for (; k; k = k->sibling)
        if (k->type != OP_PUSHMARK && !n--)
            return k;
    return NULL;
}

static bool
holds(const op_t *call, const sub_t *sub, U32 n)
{
    U32 i;
    if (n > 31 || !(call->held >> n & 1))
        return FALSE;
    for (i = 0; i < call->ncallees; i++)
        if (call->callees[i] == sub)
            return TRUE;
    return FALSE;
}

/* `by` gets what does not fit, from the read k in the sub that the call `of`
 * runs. to: where that sub must come to for it. Goes from call to call, up to
 * those where it is no argument of the caller. FALSE: nothing can be said
 * there. */
static bool
blame(pTHX_ rhei *r, const op_t *by, type_t why, const op_t *k, const op_t *to,
      const struct read *of, bool is_certain)
{
    op_t *call = of->call;
    const sub_t *sub = k->param_of;
    const U32 n = k->param - 1;
    const op_t *arg = argument(call, n);
    const struct read *up;
    struct wrong *w, **at;
    const type_t whole = why & UNDEFS ? UNDEFS : why & TEXTS ? TEXTS : KNOWN;
    bool some = FALSE;
    if (!holds(call, sub, n) || !arg || !(arg->has & why))
        return FALSE;
    /* another way leads to it too */
    if (call->turn == r->turn)
        return call->is_said;
    call->turn = r->turn;
    call->is_said = TRUE;
    /* any string for a number: only of what a match gave */
    if (why == STR) {
        const op_t *in = arg->type == OP_NULL && arg->first ? arg->first : arg;
        if (!arg->is_doubtful
            || (!arg->param_of
                && (in->var < 0 || !isDIGIT(r->vars[in->var].name[1]))))
            return call->is_said = FALSE;
    }
    is_certain =
        is_certain && call->ncallees == 1 && to->is_sure && fits(call, sub);
    if (arg->param_of)
        for (up = arg->reads; up; up = up->next)
            if (up->has & why) {
                const bool all = why == STR || !(up->has & ~(by->bad & whole));
                if (blame(aTHX_ r, by, why, arg, call, up, is_certain && all))
                    some = TRUE;
                else
                    call->is_said = FALSE;
            }
    if (arg->param_of)
        return call->is_said = call->is_said && some;
    if (!call->in || call->in->is_module)
        return call->is_said = FALSE;
    if (why == STR && !is_certain)
        return FALSE;
    if (why == STR)
        is_certain = FALSE;
    for (w = call->wrongs; w; w = w->next)
        if (w->n == n && w->sub == sub && w->is_certain >= is_certain
            && (w->is_certain
                || (w->by->taker->type == by->taker->type
                    && w->by->taker->line == by->taker->line
                    && !(w->why & UNDEFS) == !(why & UNDEFS))))
            return call->is_said;
    w = TAKE(&r->memory, 1, struct wrong);
    w->by = by;
    w->why = why;
    w->is_certain = is_certain;
    w->n = n;
    w->sub = sub;
    for (at = &call->wrongs; *at; at = &(*at)->next)
        NOOP;
    *at = w;
    return call->is_said;
}

/* The wrong types of a read that are worth a line, and whether nothing in it
 * fits. */
static type_t
wrong_of(type_t has, type_t bad, bool *is_certain)
{
    const type_t b = has & bad;
    *is_certain =
        b && b == has && (!(b & ~UNDEFS) || !(b & ~TEXTS) || !(b & ~KNOWN));
    return *is_certain ? b : b & (UNSET | WORD | KNOWN | NUMBER);
}

static void
blame_calls(pTHX_ rhei *r, op_t *k)
{
    op_t *in;
    struct read *of;
    unsigned i;
    for (in = k->first; in; in = in->sibling)
        blame_calls(aTHX_ r, in);
    if (!k->taker || k->is_meant || !k->param_of)
        return;
    for (of = k->reads; of; of = of->next) {
        bool all;
        type_t wrong = wrong_of(of->has, k->bad, &all);
        if (k->in->is_module
            && !(k->taker->type == OP_RV2AV || k->taker->type == OP_RV2HV
                 || k->taker->type == OP_RV2SV
                 || k->taker->type == OP_ENTERSUB))
            wrong &= ~k->taker->hush;
        for (i = 0; i < C_ARRAY_LENGTH(WHYS); i++) {
            r->turn++;
            if (wrong & WHYS[i]
                && blame(aTHX_ r, k, wrong & WHYS[i] & ~(type_t)STR, k,
                         k->taker, of, all))
                of->told |= WHYS[i];
            else if (wrong & WHYS[i]
                     && holds(of->call, k->param_of, k->param - 1)
                     && !(argument(of->call, k->param - 1)->has & wrong
                          & WHYS[i]))
                of->other |= WHYS[i];
        }
        r->turn++;
        if (!wrong && k->may & of->has & STR
            && !(k->in->is_module && k->taker->hush & STR))
            (void)blame(aTHX_ r, k, STR, k, k->taker, of, TRUE);
    }
}

/* Marks the ops of a sub that read an argument as it came. */
static void
mark_params(rhei *r, sub_t *sub)
{
    int at = 0;
    find_params(r, sub->tree, &at);
    drop_params(r, sub->tree, NULL);
    mark_reads(r, sub->tree, sub, moves_args(r, sub->tree, NULL, FALSE));
    (void)goes_on(r, sub->tree);
}

/* Is another one at the call enough? */
static bool
is_spare(const op_t *call, const struct wrong *w)
{
    const struct wrong *v;
    for (v = call->wrongs; v; v = v->next) {
        if (v != w && v->n == w->n && v->sub == w->sub
            && ((v->is_certain && !w->is_certain) || w->why == STR))
            return TRUE;
    }
    return FALSE;
}

/* ---- the answer */

static const char *
name_of(pTHX_ const rhei *r, const op_t *k)
{
    const op_t *in = k->first, *at = in ? in->sibling : NULL;
    /* a block of one expression */
    if ((k->type == OP_NULL || k->type == OP_SCOPE) && in) {
        while (in->sibling
               && (IS_STATEMENT(in) || (in->type == OP_NULL && !in->first)))
            in = in->sibling;
        return in->sibling ? "" : name_of(aTHX_ r, in);
    }
    if (k->var >= 0
        && (k->type == OP_PADSV || k->type == OP_RV2SV
            || (k->type == OP_NULL && k->was == OP_PADSV)))
        return r->vars[k->var].name;
    if ((k->type == OP_HELEM || k->type == OP_AELEM) && in->var >= 0 && at
        && at->type == OP_CONST && r->sets[at->constant.set].n == 1) {
        const char *text =
                       SvPVX(r->atoms[r->sets[at->constant.set].at[0]].text),
                   *name = r->vars[in->var].name + 1;
        return SvPVX(
            sv_2mortal(k->type == OP_HELEM
                           ? Perl_newSVpvf(aTHX_ "$%s{\"%s\"}", name, text)
                           : Perl_newSVpvf(aTHX_ "$%s[%s]", name, text)));
    }
    return "";
}

static void
say_what(pTHX_ rhei *r, const op_t *k, type_t t, bool is_certain,
         const op_t *call, U32 n, const sub_t *sub)
{
    const char *name = k->taker->is_c ? "" : name_of(aTHX_ r, k);
    const char *how = is_certain ? "certain" : "possible",
               *space = *name ? " " : "";
    const char *desc =
        PL_op_desc[k->taker->is_join ? OP_JOIN
                   : k->taker->type == OP_MULTICONCAT
                           && k->taker->private & OPpMULTICONCAT_FAKE
                       ? OP_SPRINTF
                   : k->taker->type == OP_NULL && k->taker->asked_by
                       ? k->taker->asked_by
                       : k->taker->type];
    SV *what = sv_newmortal();
    const OPCODE taker = k->taker->type;
    const char *kind =
        taker == OP_RV2AV   ? "an ARRAY"
        : taker == OP_RV2HV ? "a HASH"
        : taker == OP_RV2SV ? "a SCALAR"
        : (taker == OP_ENTERSUB && !k->taker->is_c) || taker == OP_RV2CV
            ? "a subroutine"
            : NULL;
    if (taker == OP_DEFINED) { /* defined &$f */
        desc = "subroutine dereference";
        if (t & KNOWN)
            kind = "a subroutine";
    }
    if (taker == OP_EXISTS && k->taker->first
        && k->taker->first->type == OP_RV2CV && t & KNOWN)
        kind = "a subroutine";
    if (taker == OP_BLESS)
        sv_setpvs(what, "");
    if (taker == OP_BLESS && !k->sibling && k->bad & WILD && t & UNDEFS)
        sv_setpvf(what, "Use of uninitialized value%s%s in %s", space, name,
                  desc);
    else if (taker == OP_BLESS && k->sibling)
        sv_setpvs(what, "Can't bless non-reference value");
    else if (taker == OP_BLESS)
        sv_setpvf(what, k->bad & WILD ? "Attempt to bless into a reference"
                                      : "Can't bless non-reference value");
    else if (taker == OP_ENTERSUB && k->taker->method
             && k->bad == (UNDEFS | (PLAIN & ~GREF)))
        sv_setpvf(what, "Can't call method%s%s%s on %s",
                  SvCUR(k->taker->method) ? " \"" : "",
                  SvPV_nolen(k->taker->method),
                  SvCUR(k->taker->method) ? "\"" : "",
                  t & UNDEFS ? "an undefined value" : "unblessed reference");
    else if (kind) {
        if (t & UNDEFS)
            sv_setpvf(what, "Can't use an undefined value as %s reference",
                      kind);
        else if (t & KNOWN)
            sv_setpvf(what, "Not %s reference",
                      taker == OP_ENTERSUB ? "a CODE" : kind);
        else if (r->sets[k->texts].n == 1)
            sv_setpvf(what, "Can't use string (\"%" SVf "\") as %s ref",
                      SVfARG(r->atoms[r->sets[k->texts].at[0]].text), kind);
        else
            sv_setpvf(what, "Can't use a string as %s ref", kind);
    }
    else if (t & UNDEFS)
        sv_setpvf(what, "Use of uninitialized value%s%s in %s", space, name,
                  desc);
    else if (t & STR)
        sv_setpvf(what, "Argument%s%s may be no number in %s", space, name,
                  desc);
    else if (t & WORD)
        sv_setpvf(what, "Argument%s%s isn't numeric in %s", space, name, desc);
    else
        sv_setpvf(what, "Reference%s%s used as a %s in %s", space, name,
                  k->may & STR ? "number" : "string", desc);
    if (call)
        PerlIO_printf(Perl_error_log,
                      "%s: argument %d of %s: %" SVf " at %s line %" LINE_Tf
                      ", called at %s line %" LINE_Tf ".\n",
                      how, (int)n + 1, SvPV_nolen(sub->name), SVfARG(what),
                      k->taker->file, k->taker->line, call->file, call->line);
    else
        PerlIO_printf(Perl_error_log,
                      "%s: %" SVf " at %s line %" LINE_Tf ".\n", how,
                      SVfARG(what), k->taker->file, k->taker->line);
}

/* What k takes for the calls where it is not said. */
static type_t
not_told(const op_t *k, type_t why)
{
    type_t t = NONE, more = k->untold;
    bool some = FALSE;
    const struct read *of;
    for (of = k->reads; of; of = of->next) {
        if (of->told & why)
            some = TRUE;
        else if (of->other & why)
            more |= of->has;
        else
            t |= of->has;
    }
    /* (a sub that is read for many calls at once, or in itself, has those that
     * were said too) */
    return (some ? t : t | more) & why;
}

/* The findings under o, in the order of the program. Certain: no value that
 * can be there fits. Possible: one of those that the program itself writes
 * does not. Of a module only what it asks is answered. */
static int
answer_for(pTHX_ rhei *r, op_t *o, bool is_module)
{
    int n = 0;
    op_t *k;
    for (k = o->first; k; k = k->sibling) {
        n += answer_for(aTHX_ r, k, is_module);
        if (k->taker && k->has && !k->is_meant && !is_module) {
            bool is_certain;
            const type_t wrong = wrong_of(k->has, k->bad, &is_certain);
            unsigned i;
            for (i = 0; i < C_ARRAY_LENGTH(WHYS); i++)
                if (wrong & not_told(k, WHYS[i])) {
                    say_what(aTHX_ r, k, WHYS[i] & ~(type_t)STR, is_certain,
                             NULL, 0, NULL);
                    n++;
                }
        }
    }
    if (!is_module) {
        const struct wrong *w;
        for (w = o->wrongs; w; w = w->next)
            if (!is_spare(o, w)) {
                say_what(aTHX_ r, w->by, w->why, w->is_certain, o, w->n,
                         w->sub);
                n++;
            }
    }
    if (o->says && !o->fine && !o->differs && !is_module) {
        PerlIO_printf(Perl_error_log, "certain: %s at %s line %" LINE_Tf ".\n",
                      o->says, o->file, o->says_line ? o->says_line : o->line);
        n++;
    }
    if (o->lost && !is_module) {
        PerlIO_printf(Perl_error_log, "%s: %s at %s line %" LINE_Tf ".\n",
                      o->found ? "possible" : "certain", o->lost, o->file,
                      o->line);
        n++;
    }
    if (o->asked) {
        SV *types = newSVpvs_flags("", SVs_TEMP);
        op_t *what;
        k = o->first;
        if (k->type == OP_NULL && k->was == OP_LIST)
            k = k->first;
        for (; k->sibling; k = k->sibling)
            if (k->type != OP_PUSHMARK)
                Perl_sv_catpvf(aTHX_ types, "%s%" SVf,
                               SvCUR(types) ? ", " : "",
                               SVfARG(show(aTHX_ k->has)));
        what = k->first;
        PerlIO_printf(
            Perl_error_log, "%s(%" SVf ") at %s line %" LINE_Tf ".\n",
            GvNAME(isGV_with_GP(what->callee) ? (GV *)what->callee
                                              : CvGV((CV *)what->callee)),
            SVfARG(types), o->file, o->line);
    }
    return n;
}

/* The names of some files are known only when the program is read. So another
 * process reads it, and says which files it wants; then these are compiled,
 * and yet another one reads it. TRUE: this is that process, or none is needed.
 */
static bool
can_read(pTHX_ rhei *r, int *status)
{
#if defined(HAS_FORK) && defined(HAS_SIGACTION)
    int turn;
    for (turn = 0; PL_minus_c && r->asks && !r->gave_up && turn < MOST_TURNS;
         turn++) {
        SV *said;
        char part[512];
        const char *at, *end;
        SSize_t n;
        int ended = 0, fd;
        FILE *in;
        in = tmpfile();
        if (!in)
            break;
        fd = fileno(in);
        if (!other_process(aTHX_ &ended)) {
            r->wanted = newAV();
            r->wants = fd;
            r->is_child = TRUE;
            return TRUE;
        }
        said = newSVpvs_flags("", SVs_TEMP);
        lseek(fd, 0, SEEK_SET);
        while ((n = read(fd, part, sizeof(part))) > 0)
            sv_catpvn(said, part, n);
        fclose(in);
        if (WIFSIGNALED(ended)) {
            give_up(aTHX_ r, "the process that reads it ended");
            return TRUE;
        }
        *status = WEXITSTATUS(ended);
        if (*status != GO_ON)
            return FALSE;
        end = SvEND(said);
        for (at = SvPVX(said); at < end; at += strlen(at) + 1)
            if (at[0] == 'g') {
                if (!r->opened)
                    r->opened = newAV();
                av_push(
                    r->opened,
                    SvREFCNT_inc((SV *)gv_fetchpvn_flags(
                        at + 1, strlen(at + 1),
                        GV_ADDMULTI
                            | (is_utf8_string((const U8 *)at + 1, 0) ? SVf_UTF8
                                                                     : 0),
                        SVt_PV)));
            }
            else
                (void)file_of(
                    aTHX_ r, newSVpvn_flags(at + 1, strlen(at + 1), SVs_TEMP),
                    at[0] == 'r'   ? 0
                    : at[0] == 'l' ? G_LIST
                                   : G_SCALAR,
                    PL_defstash); /* shortcut: a name made at run time is read
                                     in main. Send the package too once a
                                     program needs it */
        gather(aTHX_ r);
    }
#endif
    return TRUE;
}

/* 0: types OK. 1: something was found. 2: not checked. */
static int
answer(pTHX_ rhei *r)
{
    int n = 0;
    ENTER;
    SAVETMPS;
    if (!r->gave_up)
        gather(aTHX_ r);
    if (!r->gave_up && !can_read(aTHX_ r, &n)) {
        FREETMPS;
        LEAVE;
        return n;
    }
    n = 0;
    if (!r->gave_up)
        follow(aTHX_ r);
    if (r->wanted && av_count(r->wanted)) {
        for (n = 0; n < (int)av_count(r->wanted); n++) {
            STRLEN len;
            const char *name = SvPV(AvARRAY(r->wanted)[n], len);
            if (write(r->wants, name, len + 1) < 0)
                break;
        }
        my_end(GO_ON);
    }
    if (r->gave_up || (r->causes && av_count(r->causes))) {
        SSize_t i;
        if (!r->causes)
            r->causes = newAV();
        if (r->gave_up)
            av_push(r->causes, SvREFCNT_inc(r->gave_up));
        else
            r->gave_up = newSVsv(*av_fetch(r->causes, 0, 0));
        for (i = 0; i <= av_top_index(r->causes); i++)
            PerlIO_printf(Perl_error_log, "%s types not checked: %" SVf ".\n",
                          PL_origfilename, SVfARG(*av_fetch(r->causes, i, 0)));
    }
    else {
        sub_t *sub;
        int v;
        for (v = 0; v < r->nvars; v++)
            if (r->vars[v].named && strEQ(r->vars[v].name, "%SIG"))
                r->may_stop = TRUE;
        for (sub = r->subs; sub; sub = sub->next)
            if (sub->was_read && sub->tree)
                mark_params(r, sub);
        for (sub = r->subs; sub; sub = sub->next)
            if (sub->was_read && sub->tree)
                blame_calls(aTHX_ r, sub->tree);
        for (sub = r->subs; sub; sub = sub->next)
            if (!sub->is_module || sub->was_read)
                n += answer_for(aTHX_ r, sub->tree, sub->is_module);
        if (!n)
            PerlIO_printf(Perl_error_log, "%s types OK\n", PL_origfilename);
    }
    /* it may have a layer, such as :encoding, that perl does not flush at its
     * end */
    PerlIO_flush(Perl_error_log);
    n = r->gave_up ? 2 : n ? 1 : 0;
    FREETMPS;
    LEAVE;
    return n;
}

/* ---- the hook */

/* What `use Devel::Rhei` is given: -causes, or the name of a function. */
static void
ask(pTHX_ rhei *r, SV *what)
{
    if (!strEQ(SvPV_nolen(what), "-causes"))
        av_push(r->asked, newSVsv(what));
    else if (!r->causes)
        r->causes = newAV();
}

static void
finish(pTHX_ rhei *r)
{
    int i;
    Safefree(r->atoms);
    Safefree(r->ever);
    Safefree(r->late);
    Safefree(r->atom_index);
    Safefree(r->sets);
    Safefree(r->set_index);
    Safefree(r->seen);
    Safefree(r->handed);
    Safefree(r->fit_to);
    Safefree(r->fit_from);
    drop_runs(r);
    Safefree(r->seen_sets);
    SvREFCNT_dec(r->texts);
    SvREFCNT_dec(r->others);
    SvREFCNT_dec(r->in_c);
    SvREFCNT_dec(r->opened);
    SvREFCNT_dec(r->uses);
    for (; r->files; r->files = r->files->next)
        SvREFCNT_dec(r->files->touched);
    SvREFCNT_dec(r->had);
    SvREFCNT_dec(r->wanted);
    SvREFCNT_dec(r->data_at);
    SvREFCNT_dec(r->methods);
    Safefree(r->data);
    SvREFCNT_dec(r->var_index);
    give_back(&r->scratch);
    for (i = 0; i < r->nvars; i++)
        if (r->vars[i].pad)
            PadnameREFCNT_dec(r->vars[i].pad);
    Safefree(r->vars);
    for (; r->tellers; r->tellers = r->tellers->next) {
        Safefree(r->tellers->at);
        Safefree(r->tellers->told);
        Safefree(r->tellers->deeds);
    }
    give_back(&r->memory);
    SvREFCNT_dec(r->keep);
    SvREFCNT_dec(r->asked);
    SvREFCNT_dec(r->gave_up);
    SvREFCNT_dec(r->causes);
    Safefree(r);
}

/* Once, when the program has compiled. With -c the answer is the status of
 * perl too. */
static void
conclude(pTHX)
{
    dMY_CXT;
    rhei *r = MY_CXT.program;
    int status;
    dSAVE_ERRNO;
    if (!r)
        return;
    MY_CXT.program = NULL;
    if (PL_peepp == rhei_peep)
        PL_peepp = MY_CXT.original;
    status = answer(aTHX_ r);
    if (r->is_child)
        my_end(status);
    finish(aTHX_ r);
    RESTORE_ERRNO;
    if (PL_minus_c && status)
        my_exit(status);
}

/* perl calls this for each sub that has compiled and for the main program, but
 * also for a list of constants or the code in a pattern. What a `require` or a
 * string eval compiles now is a module. */
static void
rhei_peep(pTHX_ OP *start)
{
    dMY_CXT;
    rhei *r = MY_CXT.program;
    if (r && PL_compcv && !(PL_parser && PL_parser->error_count)) {
        if (CvROOT(PL_compcv))
            capture(aTHX_ r, PL_compcv, CvROOT(PL_compcv), FALSE,
                    cBOOL(PL_in_eval), FALSE);
        else if (PL_main_root && !PL_in_eval) {
            if (PL_checkav && AvFILLp(PL_checkav) >= 0
                && AvARRAY(PL_checkav)[AvFILLp(PL_checkav)]
                       == (SV *)MY_CXT.at_check)
                SvREFCNT_dec(av_pop(PL_checkav)); /* it would empty $@ */
            capture(aTHX_ r, PL_compcv, PL_main_root, TRUE, FALSE, FALSE);
            conclude(aTHX);
        }
    }
    if (r && PL_in_eval && !CvROOT(PL_compcv) && PL_eval_root
        && compiles_file(aTHX_ r)) {
        capture(aTHX_ r, PL_compcv, PL_eval_root, FALSE, TRUE, TRUE);
        MY_CXT.original(aTHX_ start);
        while (start->op_next
               && (start->op_type == OP_NULL || start->op_type == OP_SCOPE
                   || start->op_type == OP_SCALAR
                   || start->op_type == OP_LINESEQ))
            start = start->op_next;
        start->op_ppaddr = pp_not_run;
        return;
    }
    MY_CXT.original(aTHX_ start);
}

static void
at_exit(pTHX_ void *unused)
{
    dMY_CXT;
    PERL_UNUSED_ARG(unused);
    if (MY_CXT.program)
        finish(aTHX_ MY_CXT.program);
    MY_CXT.program = NULL;
}

MODULE = Devel::Rhei  PACKAGE = Devel::Rhei

PROTOTYPES: DISABLE

BOOT:
{
    MY_CXT_INIT;
    MY_CXT.program = NULL;
    MY_CXT.original = PL_peepp;
    MY_CXT.at_check = NULL;
}

void
import(const char *class, ...)
  PREINIT:
    dMY_CXT;
    rhei *r;
    int i;
  CODE:
    PERL_UNUSED_VAR(class);
    if (MY_CXT.program)
        for (i = 1; i < items; i++)
            ask(aTHX_ MY_CXT.program, ST(i));
    if (PL_phase != PERL_PHASE_START || MY_CXT.program) XSRETURN_EMPTY;
    Newxz(r, 1, rhei);
    r->last_sub = &r->subs;
    r->last_file = &r->files;
    r->compiles = -1;
    r->many_turn = 1;
    r->keep = newAV();
    r->asked = newAV();
    r->texts = newHV();
    r->others = newHV();
    r->in_c = newHV();
    r->data_at = newHV();
    r->methods = newHV();
    r->var_index = newHV();
    for (i = 1; i < items; i++) ask(aTHX_ r, ST(i));
    if (CopLINE(PL_curcop)) {       /* it is 0 for -M */
        r->over = TRUE;
        r->line = CopLINE(PL_curcop);
        give_up(aTHX_ r,
                "it was loaded when part of the program had been read, "
                "so use -MDevel::Rhei");
    }
    MY_CXT.program = r;
    MY_CXT.original = PL_peepp;
    PL_peepp = rhei_peep;
    Perl_call_atexit(aTHX_ at_exit, NULL);
    /* a program that has nothing but subs has no main program for perl to
     * optimise */
    MY_CXT.at_check = get_cv("Devel::Rhei::_at_check", 0);
    if (!PL_checkav) PL_checkav = newAV();
    av_push(PL_checkav, SvREFCNT_inc((SV *)MY_CXT.at_check));

void
_ignore(...)
  CODE:
    /* the warnings of a file come when the program reads it */
    PERL_UNUSED_VAR(items);

void
_at_check()
  CODE:
    /* perl runs CHECK blocks after an error or an exit too, and is then in
     * the middle of a sub or has a status */
    if (!PL_compcv && !PL_statusvalue) conclude(aTHX);

#ifdef USE_ITHREADS

void
CLONE(...)
  CODE:
    PERL_UNUSED_VAR(items);
    MY_CXT_CLONE;
    MY_CXT.program = NULL;

#endif
