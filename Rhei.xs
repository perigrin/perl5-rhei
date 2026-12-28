/* ABOUTME: Finds the types in a program from its ops, before it runs, and the values it converts badly.
 * ABOUTME: In order: types, lists, the copy of the ops, states, the rules for each op, the answer, the hook. */
#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

/* ---- memory: blocks that are given back all at once */

typedef struct chunk { struct chunk *next; size_t used, size, all; } chunk;    /* all: with those before it */
#define CHUNK_HEAD ((sizeof(chunk) + 15) & ~(size_t)15)

static void *
take(pTHX_ chunk **pool, size_t size)
{
    chunk *b = *pool;
    size = (size + 15) & ~(size_t)15;
    if (!b || b->used + size > b->size) {
        const size_t want = size + CHUNK_HEAD > 65536 ? size + CHUNK_HEAD : 65536;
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
#define TAKE(pool, n, type) ((type *)take(aTHX_ (pool), (n) * sizeof(type)))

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
 * Two members are kept apart that a person sees as one: UNSET is an undef that the program itself wrote, and WORD
 * a string in the program that is no number. The answer tells them from an undef or a string of which less is known. */

typedef U32 type_t;
enum {
    UNDEF = 1 << 0, UNSET = 1 << 1, TRUE_ = 1 << 2, FALSE_ = 1 << 3, INT = 1 << 4, NUM = 1 << 5, INF_ = 1 << 6,
    NAN_ = 1 << 7, WORD = 1 << 8, STR = 1 << 9, DUAL = 1 << 10, GLOB = 1 << 11, AREF = 1 << 12, HREF = 1 << 13,
    CREF = 1 << 14, REF_ = 1 << 15
};
#define NONE    0
#define UNDEFS  (UNDEF | UNSET)
#define REFS    (AREF | HREF | CREF | REF_)
#define WHOLE   (TRUE_ | FALSE_ | INT)              /* a whole number, however large */
#define BOOL_   (TRUE_ | FALSE_)
#define FLOAT   (NUM | INF_ | NAN_)
#define ANY     (UNDEF | STR | DUAL | GLOB | REF_)  /* each other member is under one of these */

/* What is left where a test of the value holds, and where it fails. Overloading needs an object, and a program
 * that makes one has an op without a rule. */
#define IF_TRUE(t)  ((t) & ~(UNDEFS | FALSE_))
#define IF_FALSE(t) ((t) & ~(TRUE_ | INF_ | NAN_ | REFS))

static SV *
show(pTHX_ type_t t)
{
    static const struct { type_t bit; const char *name; } NAMES[] = {
        { AREF, "ArrayRef" }, { CREF, "CodeRef" }, { DUAL, "DualVar" }, { FALSE_, "False" }, { GLOB, "Glob" },
        { HREF, "HashRef" }, { INF_, "Inf" }, { INT, "Int" }, { NAN_, "NaN" }, { NUM, "Num" }, { REF_, "Ref" },
        { STR, "Str" }, { TRUE_, "True" }, { UNDEF, "Undef" }
    };
    SV *out = newSVpvs_flags("", SVs_TEMP);
    unsigned i;
    if (t & UNSET) t |= UNDEF;
    if (t & WORD) t |= STR;
    if ((t & ANY) == ANY) return newSVpvs_flags("Scalar", SVs_TEMP);
    if (!t) return newSVpvs_flags("None", SVs_TEMP);
    if (t & STR) t &= ~(FLOAT | INT | TRUE_);        /* a member under another is not shown */
    if (t & NUM) t &= ~(INT | TRUE_);
    if (t & INT) t &= ~TRUE_;
    if (t & DUAL) t &= ~FALSE_;
    if (t & REF_) t &= ~(AREF | HREF | CREF);
    for (i = 0; i < C_ARRAY_LENGTH(NAMES); i++)
        if (t & NAMES[i].bit) Perl_sv_catpvf(aTHX_ out, "%s%s", SvCUR(out) ? " | " : "", NAMES[i].name);
    return out;
}

static type_t
type_of_number(NV n)
{
    return Perl_isnan(n) ? NAN_ : Perl_isinf(n) ? INF_ : Perl_floor(n) == n ? INT : NUM;
}

/* The type of a value that is there now. A string is a number only if it is just what perl prints for that number. */
static type_t
type_of(pTHX_ SV *sv)
{
    STRLEN len;
    const char *pv;
    UV uv;
    int kind;
    SV *number;
    if (!sv || !SvOK(sv)) return UNDEF;
    if (SvROK(sv)) return REF_;
    if (isGV_with_GP(sv)) return GLOB;
    if (SvIsBOOL(sv)) return SvTRUE_nomg(sv) ? TRUE_ : FALSE_;
    if (!SvPOK(sv)) return SvNIOK(sv) ? type_of_number(SvNV_nomg(sv)) : ANY;
    pv = SvPV_nomg(sv, len);
    kind = grok_number(pv, len, &uv);
    if (SvNIOK(sv) && (!kind || SvNV_nomg(sv) != Atof(pv))) return DUAL;
    if (!looks_like_number(sv)) return WORD;
    if (!kind || kind & (IS_NUMBER_INFINITY | IS_NUMBER_NAN)) return STR;
    number = sv_newmortal();
    if ((kind & (IS_NUMBER_IN_UV | IS_NUMBER_NOT_INT)) == IS_NUMBER_IN_UV && !(kind & IS_NUMBER_NEG)) sv_setuv(number, uv);
    else if ((kind & (IS_NUMBER_IN_UV | IS_NUMBER_NOT_INT)) == IS_NUMBER_IN_UV && uv <= (UV)IV_MAX) sv_setiv(number, -(IV)uv);
    else sv_setnv(number, Atof(pv));
    return sv_eq(number, sv) ? type_of_number(SvNV_nomg(number)) : STR;
}

/* ---- lists: a type to each position. The first `always` of them are always there. After the last may come any
 * number of values of the type `rest`, or none if that is NONE. */

#define MOST 8    /* positions that are kept; later ones go to the rest */
typedef struct { type_t at[MOST], rest; int n, always; } list_t;
static const list_t EMPTY;

static void
list_push(list_t *l, type_t t, bool always)
{
    if (l->n == MOST) { l->rest |= t; return; }
    l->at[l->n++] = t;
    if (always) l->always = l->n;
}

static type_t
list_any(const list_t *l)
{
    type_t t = l->rest;
    int i;
    for (i = 0; i < l->n; i++) t |= l->at[i];
    return t;
}

/* What reading position i gives. */
static type_t
list_at(const list_t *l, int i)
{
    return i < l->always ? l->at[i] : (i < l->n ? l->at[i] : l->rest) | UNDEF;
}

static list_t
list_join(const list_t *a, const list_t *b)
{
    list_t l = EMPTY;
    int i;
    l.n = a->n > b->n ? a->n : b->n;
    l.always = a->always < b->always ? a->always : b->always;
    l.rest = a->rest | b->rest;
    for (i = 0; i < l.n; i++) l.at[i] = (i < a->n ? a->at[i] : a->rest) | (i < b->n ? b->at[i] : b->rest);
    return l;
}

/* a with b after it. Each length that a may have moves b. */
static list_t
list_append(const list_t *a, const list_t *b)
{
    list_t all = EMPTY;
    int length, i;
    if (a->rest) {
        all = *a;
        all.rest |= list_any(b);
        for (i = a->always; i < a->n; i++) all.at[i] |= list_any(b);
        return all;
    }
    for (length = a->always; length <= a->n; length++) {
        list_t one = EMPTY;
        for (i = 0; i < length; i++) list_push(&one, a->at[i], TRUE);
        for (i = 0; i < b->n; i++) list_push(&one, b->at[i], i < b->always);
        one.rest |= b->rest;
        all = length == a->always ? one : list_join(&all, &one);
    }
    return all;
}

/* ---- the program. The ops are copied before the peephole optimiser changes them, and perl may free them later. */

typedef struct op_t {
    struct op_t *first, *sibling;
    OPCODE type, was;               /* was: what it was before perl made it null */
    U8 flags, private;
    line_t line;
    const char *file, *label;       /* label: of a statement, or where a last, next or redo goes */
    PADOFFSET targ;
    int var;                        /* the variable it works on, or -1 */
    SV *callee;                     /* of a gv: its glob, or the sub itself */
    type_t constant;
    type_t has;                     /* what its value may be when an operator takes it */
    const struct op_t *taker;       /* that operator */
    type_t bad, may;                /* what does not fit there, and what may not */
    bool asked;                     /* it is an argument of a call that was asked about */
} op_t;

typedef struct sub_t {
    struct sub_t *next;
    const OP *root;
    SV *name;
    op_t *tree;
    line_t line;                    /* its first line, and file */
    const char *file;
    int index;
    bool is_main;
    type_t *writes;                 /* to each variable, all types that it writes */
    char *calls;                    /* each sub that it calls */
    char *seen;                     /* (written_by has been here) */
    bool gives;                     /* it can return, and then gives this: */
    type_t scalar;
    list_t list;
} sub_t;

typedef struct {
    PADNAME *pad;                   /* the declaration of a lexical, or NULL */
    GV *gv;                         /* the glob of a package variable, or NULL */
    const char *name;
    line_t line;                    /* where it was first named */
    int owner;                      /* the sub with its `my`, or -1 */
    bool shared;                    /* another sub names it too */
    bool perls;                     /* perl itself reads or writes it */
    bool hides;                     /* a local puts another value behind its name */
    bool loops;                     /* a foreach makes it a name for each item */
    type_t first;                   /* what it has before the program runs */
    type_t total;                   /* all that is written to it */
} var_t;

typedef struct frame frame;
typedef struct {
    chunk *memory, *scratch;        /* scratch: for one reading of one sub */
    AV *asked;                      /* names of functions whose calls are asked about */
    AV *keep;                       /* globs that must not be freed yet */
    sub_t *subs, **last_sub;
    int nsubs;
    var_t *vars;
    int nvars, cap;
    SV *gave_up;                    /* why, or NULL */
    /* while copying, and while following: */
    const char *file, *label;
    line_t line;
    line_t first_line;              /* of the sub that is copied */
    sub_t *here;
    frame *frame;
    bool changed;
    bool defers;                    /* the program has a defer block */
    bool fatal;                     /* a warning about a way out of an eval may die */
    int leaving;                    /* how many leave_to are at work, one in another */
    U32 stamp;                      /* the last write */
} rhei;

static void
give_up(pTHX_ rhei *r, const char *why, ...)
{
    va_list args;
    if (r->gave_up) return;
    va_start(args, why);
    r->gave_up = newSVpvs("");
    sv_vcatpvf(r->gave_up, why, &args);
    va_end(args);
    Perl_sv_catpvf(aTHX_ r->gave_up, " at %s line %" LINE_Tf, r->file ? r->file : PL_origfilename, r->line);
}

static const char *
copy_text(pTHX_ rhei *r, const char *text, STRLEN len)
{
    char *to = TAKE(&r->memory, len + 1, char);
    Copy(text, to, len, char);
    return to;
}

static int
new_var(pTHX_ rhei *r, PADNAME *pad, GV *gv, const char *name, STRLEN len)
{
    var_t *v;
    int i;
    for (i = 0; i < r->nvars; i++)      /* shortcut: a linear search, use a hash if programs with thousands of variables are slow */
        if (pad ? r->vars[i].pad == pad : r->vars[i].gv == gv) return i;
    if (r->nvars == r->cap) {
        r->cap = r->cap ? r->cap * 2 : 64;
        Renew(r->vars, r->cap, var_t);
    }
    v = &r->vars[r->nvars];
    Zero(v, 1, var_t);
    v->owner = -1;
    v->name = copy_text(aTHX_ r, name, len);
    v->line = r->line;
    if (pad) { v->pad = pad; PadnameREFCNT_inc(pad); }
    if (gv) { v->gv = gv; av_push(r->keep, SvREFCNT_inc_simple_NN((SV *)gv)); }
    return r->nvars++;
}

/* The variable in a slot of a pad: the same number in each sub that can see it, or -1 for a slot that has no name. */
static int
pad_var(pTHX_ rhei *r, CV *cv, PADOFFSET targ)
{
    PADNAMELIST *names = PadlistNAMES(CvPADLIST(cv));
    PADNAME *name;
    if (!targ || (SSize_t)targ > PadnamelistMAX(names)) return -1;
    name = PadnamelistARRAY(names)[targ];
    if (!name || !PadnamePV(name) || !PadnameLEN(name)) return -1;
    while (PadnameOUTER(name)) {        /* it is declared further out, and this slot says where */
        const PADOFFSET at = PARENT_PAD_INDEX(name);
        cv = CvOUTSIDE(cv);
        if (!cv || !CvPADLIST(cv)) { give_up(aTHX_ r, "a variable of a sub that is gone"); return -1; }
        name = PadnamelistARRAY(PadlistNAMES(CvPADLIST(cv)))[at];
    }
    return new_var(aTHX_ r, name, NULL, PadnamePV(name), PadnameLEN(name));
}

static int
glob_var(pTHX_ rhei *r, GV *gv)
{
    const char *name = GvNAME(gv);
    SV *full;
    if (GvSTASH(gv) != PL_defstash) full = Perl_newSVpvf(aTHX_ "$%s::%s", HvNAME(GvSTASH(gv)), name);
    else if (name[0] && (U8)name[0] < ' ') full = Perl_newSVpvf(aTHX_ "$^%c%s", toCTRL(name[0]), name + 1);
    else full = Perl_newSVpvf(aTHX_ "$%s", name);
    sv_2mortal(full);
    return new_var(aTHX_ r, NULL, gv, SvPVX(full), SvCUR(full));
}

#define IS_STATEMENT(o) ((o)->type == OP_NEXTSTATE || (o)->type == OP_DBSTATE || \
                         ((o)->type == OP_NULL && ((o)->was == OP_NEXTSTATE || (o)->was == OP_DBSTATE)))
#define IS_LOOP_EXIT(type) ((type) == OP_LAST || (type) == OP_NEXT || (type) == OP_REDO)

/* shortcut: a defer block is read again for each place that leaves it, which is slow for one in another in another.
 * Join the states that leave with the same blocks to run when a real program comes to this. */
#define MOST_SCRATCH ((size_t)512 << 20)
#define DEEPEST 1000    /* the copy and the rules call themselves for each level of the program */

static op_t *
copy_op(pTHX_ rhei *r, CV *cv, OP *o, int depth)
{
    const char *was_file = r->file;
    const line_t was_line = r->line;
    op_t *to = TAKE(&r->memory, 1, op_t), **kid = &to->first;
    OP *from;
    to->type = o->op_type;
    to->flags = o->op_flags;
    to->private = o->op_private;
    to->targ = o->op_targ;
    to->var = -1;
    if (depth > DEEPEST) { give_up(aTHX_ r, "it is nested too deeply"); return to; }

    switch (o->op_type) {
    case OP_NULL:
        to->was = (OPCODE)o->op_targ;
        if (to->was == OP_NEXTSTATE || to->was == OP_DBSTATE) r->line = CopLINE(cCOPo);     /* as that of an elsif */
        break;
    case OP_NEXTSTATE: case OP_DBSTATE: {
        const char *label = CopLABEL(cCOPo), *file = CopFILE(cCOPo);
        r->line = CopLINE(cCOPo);
        if (!r->first_line) r->first_line = r->line;
        if (file && (!r->file || strNE(file, r->file))) r->file = copy_text(aTHX_ r, file, strlen(file));
        if (!specialWARN(cCOPo->cop_warnings) && isWARNf_on(cCOPo->cop_warnings, WARN_EXITING)) r->fatal = TRUE;
        if (label) to->label = copy_text(aTHX_ r, label, strlen(label));
        break;
    }
    case OP_LAST: case OP_NEXT: case OP_REDO:
        if (!(o->op_flags & (OPf_SPECIAL | OPf_STACKED | OPf_KIDS)))
            to->label = copy_text(aTHX_ r, cPVOPo->op_pv, strlen(cPVOPo->op_pv));
        break;
    case OP_CONST:
        to->constant = type_of(aTHX_ cSVOPo_sv);
        break;
    case OP_GV:
        to->callee = (SV *)cGVOPo_gv;
        if (to->callee) {
            if (SvROK(to->callee)) to->callee = SvRV(to->callee);
            av_push(r->keep, SvREFCNT_inc_simple_NN(to->callee));
        }
        break;
    case OP_ENTER: case OP_LEAVE: case OP_LEAVESUB: case OP_LEAVELOOP: case OP_LEAVETRY: case OP_ITER:
        break;                          /* their target, if any, is a number of another kind */
    default:
        to->var = pad_var(aTHX_ r, cv, o->op_targ);
    }
    to->line = r->line;
    to->file = r->file;
    if (o->op_flags & OPf_KIDS)
        for (from = cUNOPo->op_first; from; from = OpSIBLING(from)) {
            *kid = copy_op(aTHX_ r, cv, from, depth + 1);
            kid = &(*kid)->sibling;
        }
    if (!IS_STATEMENT(to) && was_line) {        /* a statement has its line up to the end of its block, as perl sees it */
        r->line = was_line;
        r->file = was_file;
    }
    if ((o->op_type == OP_RV2SV || o->op_type == OP_RV2GV) && to->first && to->first->type == OP_GV
        && to->first->callee && isGV_with_GP(to->first->callee))
        to->var = glob_var(aTHX_ r, (GV *)to->first->callee);
    if (o->op_type == OP_ENTERITER && to->var < 0) {      /* the variable is the last kid: *_ or *{$x} */
        op_t *k = to->first;
        while (k && k->sibling) k = k->sibling;
        if (k && k->type == OP_RV2GV) to->var = k->var;
        else if (k && k->type == OP_GV && k->callee && isGV_with_GP(k->callee)) to->var = glob_var(aTHX_ r, (GV *)k->callee);
    }
    return to;
}

static bool
has_require(const op_t *o)
{
    const op_t *k;
    if (o->type == OP_REQUIRE) return TRUE;
    for (k = o->first; k; k = k->sibling)
        if (has_require(k)) return TRUE;
    return FALSE;
}

/* A `use` line is a BEGIN block of a known shape. By now it has run, and only the code of a module had a part in it. */
static bool
is_use(const op_t *o)
{
    const op_t *k;
    switch (o->type) {
    case OP_LEAVESUB: case OP_LINESEQ: case OP_NEXTSTATE: case OP_DBSTATE: case OP_REQUIRE: case OP_CONST: case OP_ENTERSUB:
    case OP_PUSHMARK: case OP_METHOD_NAMED: case OP_NULL: case OP_STUB: case OP_SPLIT: case OP_ANONLIST: case OP_ANONHASH:
    case OP_EMPTYAVHV: case OP_LIST:
        break;
    default:
        return FALSE;
    }
    if (o->var >= 0) return FALSE;
    if (o->type == OP_LEAVESUB && !has_require(o)) return FALSE;
    for (k = o->first; k; k = k->sibling)
        if (!is_use(k)) return FALSE;
    return TRUE;
}

static void
capture(pTHX_ rhei *r, CV *cv, OP *root, bool is_main)
{
    static const char *const BLOCKS[] = { "BEGIN", "UNITCHECK", "CHECK", "INIT" };
    const char *name = is_main ? "" : GvNAME(CvGV(cv));
    sub_t *sub;
    op_t *tree;
    unsigned i;
    if (r->gave_up) return;
    r->file = NULL;
    r->line = r->first_line = 0;
    tree = copy_op(aTHX_ r, cv, root, 0);
    if (r->gave_up) return;
    r->line = r->first_line;
    for (i = 0; i < C_ARRAY_LENGTH(BLOCKS); i++)
        if (strEQ(name, BLOCKS[i])) {
            if (i || !is_use(tree)) give_up(aTHX_ r, "%s %s block", name[0] == 'I' ? "an" : "a", name);
            return;
        }
    if (strEQ(name, "import") || strEQ(name, "unimport") || strEQ(name, "VERSION")) {
        give_up(aTHX_ r, "a sub named %s, which a `use` line may call", name);
        return;
    }
    sub = TAKE(&r->memory, 1, sub_t);
    sub->root = root;
    sub->name = newSVpv(name, 0);
    av_push(r->keep, sub->name);
    sub->tree = tree;
    sub->line = r->first_line;
    sub->file = r->file;
    sub->index = r->nsubs++;
    sub->is_main = is_main;
    *r->last_sub = sub;
    r->last_sub = &sub->next;
}

/* ---- states: what each variable has at one point of a sub, and what to do on the way out of the open scopes */

/* A write gives a variable a new stamp, so that a later reader can tell that there was one. */
typedef struct { type_t type; U32 stamp; } slot;

typedef struct undo {
    struct undo *next;              /* the one opened before it */
    int depth;                      /* how many there are, with this one */
    int var;                        /* a local, which gets its old value back, or -1 */
    slot was;
    op_t *block;                    /* a defer block, which runs */
} undo;
#define DEPTH(s) ((s)->undo ? (s)->undo->depth : 0)

/* shortcut: a state has a slot for every variable of the program, give each sub its own when large programs are slow */
typedef struct { bool dead; undo *undo; slot vars[1]; } state;   /* dead: nothing comes here */

/* What an op gives: any number of items. An item is one value that is known now, or a variable, which is read when
 * its operator runs and not before, or what one of several ways gave. */
typedef struct held { struct held *next; int var; U32 stamp; } held;
typedef struct item {
    struct item *next;
    enum { VALUE, VARIABLE, SOME } kind;
    int var;
    type_t type;                    /* of a value; and of SOME where one value is wanted */
    list_t list;                    /* of SOME where a list is wanted */
    U32 stamp;                      /* of the variable, when the item was made */
    held *held;                     /* the variables that SOME may stand for: a later write to one is seen */
} item;
typedef struct { item *first, *last; } items;
static const items NOTHING;

/* A loop, an eval or a sub that is open, or a defer block that runs, with the states that leave it on each way */
struct frame {
    frame *up;
    enum { SUB, IN_LOOP, EVAL, DEFER } kind;
    const char *label;
    int depth;
    state *next, *last, *redo, *dies, *out;
    bool gives;
    type_t scalar;
    list_t list;
};

static items op(pTHX_ rhei *r, state *s, op_t *o);

static size_t
state_size(const rhei *r)
{
    return sizeof(state) + r->nvars * sizeof(slot);
}

static state *
copy_state(pTHX_ rhei *r, const state *s)
{
    state *to = (state *)take(aTHX_ &r->scratch, state_size(r));
    Copy(s, to, state_size(r), char);
    return to;
}

static undo *
meet_undo(pTHX_ rhei *r, undo *a, undo *b)
{
    undo *u;
    if (a == b) return a;
    if (!a || !b || a->var != b->var || a->block != b->block) {
        give_up(aTHX_ r, "a local or a defer that only one way comes to");
        return a;
    }
    u = TAKE(&r->scratch, 1, undo);
    *u = *a;
    u->next = meet_undo(aTHX_ r, a->next, b->next);
    u->was.type |= b->was.type;
    if (a->was.stamp != b->was.stamp) u->was.stamp = ++r->stamp;
    return u;
}

/* *a becomes the state where the way of *a and that of b meet. True if that adds to it. */
static bool
meet(pTHX_ rhei *r, state **a, const state *b)
{
    bool grew = FALSE;
    int i;
    if (!b || b->dead) return FALSE;
    if (!*a || (*a)->dead) {
        if (*a) Copy(b, *a, state_size(r), char);
        else *a = copy_state(aTHX_ r, b);
        return TRUE;
    }
    (*a)->undo = meet_undo(aTHX_ r, (*a)->undo, b->undo);
    for (i = 0; i < r->nvars; i++) {
        slot *mine = &(*a)->vars[i];
        if ((mine->type | b->vars[i].type) != mine->type) grew = TRUE;
        mine->type |= b->vars[i].type;
        if (mine->stamp != b->vars[i].stamp) mine->stamp = ++r->stamp;
    }
    return grew;
}

static state *
dead_state(pTHX_ rhei *r)
{
    state *s = (state *)take(aTHX_ &r->scratch, state_size(r));
    s->dead = TRUE;
    return s;
}

/* Undoes what was opened since there were `depth` of them, the newest first. */
static void
unwind(pTHX_ rhei *r, state *s, int depth)
{
    while (!s->dead && DEPTH(s) > depth) {
        undo *u = s->undo;
        s->undo = u->next;
        if (u->block) {
            frame f;
            Zero(&f, 1, frame);
            f.kind = DEFER;
            f.up = r->frame;
            f.depth = DEPTH(s);
            r->frame = &f;
            op(aTHX_ r, s, u->block);
            r->frame = f.up;
        }
        else s->vars[u->var] = u->was;
    }
}

/* The state s goes to one of the ways out of the frame f. What is open inside f is undone on the way. */
static void
leave_to(pTHX_ rhei *r, frame *f, state **way, const state *s)
{
    if (s->dead) return;
    if (DEPTH(s) > f->depth) {
        state *copy = copy_state(aTHX_ r, s);
        frame *was = r->frame;
        if (r->leaving == DEEPEST) { give_up(aTHX_ r, "it takes too much memory to read"); return; }
        r->leaving++;
        r->frame = f;
        unwind(aTHX_ r, copy, f->depth);
        r->frame = was;
        r->leaving--;
        s = copy;
    }
    meet(aTHX_ r, way, s);
}

static void
may_die(pTHX_ rhei *r, const state *s)
{
    frame *f = r->frame;
    while (f->kind != EVAL && f->up) f = f->up;     /* the sub itself, if nothing catches it: its defer blocks run */
    if (f->kind == EVAL || s->undo) leave_to(aTHX_ r, f, &f->dies, s);
}

/* ---- variables and items */

/* All that a variable may ever have. */
static type_t
whole(const rhei *r, int var)
{
    return r->vars[var].total | r->vars[var].first;
}

static void
set(pTHX_ rhei *r, state *s, int var, type_t t)
{
    if (s->dead) return;
    s->vars[var].type = t;
    s->vars[var].stamp = ++r->stamp;
    if ((r->here->writes[var] | t) != r->here->writes[var]) {
        r->here->writes[var] |= t;
        r->vars[var].total |= t;
        r->changed = TRUE;
    }
}

static void
write_var(pTHX_ rhei *r, state *s, int var, type_t t)
{
    if (r->vars[var].perls) give_up(aTHX_ r, "a write to %s", r->vars[var].name);
    else if (r->vars[var].loops) give_up(aTHX_ r, "a write to %s, which is the variable of a foreach", r->vars[var].name);
    else set(aTHX_ r, s, var, t);
}

static type_t
read_var(const rhei *r, const state *s, int var)
{
    return r->vars[var].perls ? ANY : s->vars[var].type;
}

/* What a variable has now, for an item that was made when it had `stamp`. After a local that item is still the
 * variable of before, of which this state knows nothing. */
static type_t
read_late(const rhei *r, const state *s, int var, U32 stamp)
{
    return r->vars[var].hides && s->vars[var].stamp != stamp ? whole(r, var) : read_var(r, s, var);
}

static item *
add_item(pTHX_ rhei *r, items *to)
{
    item *i = TAKE(&r->scratch, 1, item);
    i->var = -1;
    if (to->last) to->last->next = i;
    else to->first = i;
    to->last = i;
    return i;
}

static items
value(pTHX_ rhei *r, type_t t)
{
    items is = NOTHING;
    add_item(aTHX_ r, &is)->type = t;
    return is;
}

static items
variable(pTHX_ rhei *r, const state *s, int var)
{
    items is = NOTHING;
    item *i = add_item(aTHX_ r, &is);
    i->kind = VARIABLE;
    i->var = var;
    i->stamp = s->vars[var].stamp;
    return is;
}

/* Nobody says what it gives. */
static items
anything(pTHX_ rhei *r)
{
    items is = NOTHING;
    item *i = add_item(aTHX_ r, &is);
    i->kind = SOME;
    i->type = i->list.rest = ANY;
    return is;
}

static void
append(items *to, items more)
{
    if (!more.first) return;
    if (to->last) to->last->next = more.first;
    else to->first = more.first;
    to->last = more.last;
}

static type_t
written_since(const rhei *r, const state *s, const item *i)
{
    type_t t = NONE;
    const held *h;
    for (h = i->held; h; h = h->next)
        if (s->vars[h->var].stamp != h->stamp) t |= read_late(r, s, h->var, h->stamp);
    return t;
}

/* The value of the items where one is wanted: that of the last. */
static type_t
scalar_of(const rhei *r, const state *s, items is)
{
    const item *i = is.last;
    return !i ? UNDEF : i->kind == VARIABLE ? read_late(r, s, i->var, i->stamp) : i->type | written_since(r, s, i);
}

static list_t
list_of(const rhei *r, const state *s, items is)
{
    list_t all = EMPTY;
    const item *i;
    for (i = is.first; i; i = i->next) {
        list_t one = EMPTY;
        if (i->kind == SOME) {
            const type_t more = written_since(r, s, i);
            int k;
            one = i->list;
            for (k = 0; k < one.n; k++) one.at[k] |= more;
            if (one.rest) one.rest |= more;
        }
        else list_push(&one, i->kind == VARIABLE ? read_late(r, s, i->var, i->stamp) : i->type, TRUE);
        all = list_append(&all, &one);
    }
    return all;
}

/* One item for what several ways gave, once they have met in s. ways[i] is the state in which gave[i] was given. */
static items
one_of(pTHX_ rhei *r, const state *s, state *const *ways, const items *gave, int n)
{
    items is = NOTHING;
    item *all = NULL;
    int w;
    for (w = 0; w < n; w++) {
        const item *i;
        list_t list;
        if (ways[w]->dead) continue;
        list = list_of(r, ways[w], gave[w]);
        if (all) all->list = list_join(&all->list, &list);
        else {
            all = add_item(aTHX_ r, &is);
            all->kind = SOME;
            all->list = list;
        }
        all->type |= scalar_of(r, ways[w], gave[w]);
        for (i = gave[w].first; i; i = i->next) {
            const held *from = i->held;
            held one;
            one.next = NULL;
            one.var = i->var;
            if (i->kind == VARIABLE) from = &one;
            for (; from; from = from->next) {
                held *h = TAKE(&r->scratch, 1, held);
                h->var = from->var;
                h->stamp = s->vars[from->var].stamp;
                h->next = all->held;
                all->held = h;
            }
        }
    }
    return is;
}

/* ---- what an operator takes */

#define NOT_A_NUMBER (UNDEFS | WORD | REFS)     /* what does not fit there: perl warns, or takes an address */
#define NOT_A_STRING (UNDEFS | REFS)
#define MAYBE_NUMBER (STR | DUAL | GLOB)
#define MAYBE_STRING (DUAL | GLOB)

static void
takes(op_t *kid, const op_t *taker, type_t t, type_t bad, type_t may)
{
    kid->taker = taker;
    kid->has |= t;                  /* a later turn of a loop may add to it, so the answer waits */
    kid->bad = bad;
    kid->may = may;
}

/* perl warns once for a string that is no number. From then on the variable has its number too. */
static void
converted(rhei *r, state *s, items is)
{
    const item *i = is.last;
    const held *h;
    held one;
    if (!i) return;
    one.next = NULL;
    one.var = i->var;
    for (h = i->kind == VARIABLE ? &one : i->held; h; h = h->next)
        if (s->vars[h->var].type & WORD) {
            if (i->kind == VARIABLE && !r->vars[h->var].hides) s->vars[h->var].type &= ~WORD;
            s->vars[h->var].type |= STR;
            if (!(r->here->writes[h->var] & STR)) {
                r->here->writes[h->var] |= STR;
                r->vars[h->var].total |= STR;
                r->changed = TRUE;
            }
        }
}

/* What an arithmetic operator gives. */
static type_t
sum_of(OPCODE type, type_t a, type_t b)
{
    const type_t both = a | b;
    switch (type) {
    case OP_ADD: case OP_SUBTRACT: case OP_MULTIPLY:
        if (!(both & ~(WHOLE | UNDEFS))) return INT | INF_;
        return both & ~(WHOLE | UNDEFS | INF_ | NAN_) ? FLOAT : INT | INF_ | NAN_;
    case OP_MODULO:
        return both & ~(WHOLE | UNDEFS) ? FLOAT : INT;
    case OP_DIVIDE: case OP_POW:
        return FLOAT;
    case OP_NCMP:
        return both & ~(WHOLE | UNDEFS | INF_) ? INT | UNDEF : INT;
    case OP_I_NCMP: case OP_SCMP:
    case OP_I_ADD: case OP_I_SUBTRACT: case OP_I_MULTIPLY: case OP_I_DIVIDE: case OP_I_MODULO:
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
    if (t & (UNDEFS | WHOLE | REFS)) to |= INT;
    if (t & GLOB) to |= FLOAT | STR;
    if (t & (WORD | STR | DUAL)) to |= is_up || is_minus ? STR | FLOAT : FLOAT;
    return to;
}

/* ---- the rules. Each reads an op as perl would run it, with types in place of values. */

static void
no_rule(pTHX_ rhei *r, const op_t *o)
{
    if (o->type == OP_NULL) give_up(aTHX_ r, "no rule for %s", o->was < MAXO ? PL_op_name[o->was] : "an op");
    else give_up(aTHX_ r, "no rule for %s", PL_op_name[o->type]);
}

/* The ops from k on, one after another. The last one gives the value. */
static items
statements(pTHX_ rhei *r, state *s, op_t *k)
{
    items is = NOTHING;
    for (; k; k = k->sibling) {
        if (IS_STATEMENT(k)) r->label = k->label;
        if (IS_STATEMENT(k) || k->type == OP_ENTER || k->type == OP_ENTERTRY || k->type == OP_UNSTACK) continue;
        is = op(aTHX_ r, s, k);
    }
    return is;
}

/* What a scope gives. Perl may copy it on the way out or give the variable itself, so it is what is there now or later. */
static items
block_of(pTHX_ rhei *r, state *s, op_t *first, bool has_scope)
{
    const int depth = DEPTH(s);
    items is = statements(aTHX_ r, s, first);
    if (s->dead) return NOTHING;
    if (!has_scope && DEPTH(s) > depth) {
        give_up(aTHX_ r, "a defer block that perl runs after the block it is in");
        return NOTHING;
    }
    is = one_of(aTHX_ r, s, &s, &is, 1);
    unwind(aTHX_ r, s, depth);
    return is;
}

static int
kids(const op_t *k)
{
    int n = 1;                      /* (one to spare, as there may be none) */
    for (; k; k = k->sibling) n++;
    return n;
}

/* All kids: a list. */
static items
all_of(pTHX_ rhei *r, state *s, op_t *k)
{
    items is = NOTHING;
    for (; k; k = k->sibling) append(&is, op(aTHX_ r, s, k));
    return is;
}

/* The variable gets the value back that it has now, on each way out of this scope. */
static void
keep_var(pTHX_ rhei *r, state *s, int var)
{
    undo *u = TAKE(&r->scratch, 1, undo);
    u->next = s->undo;
    u->depth = DEPTH(s) + 1;
    u->var = var;
    u->was = s->vars[var];
    s->undo = u;
}

/* The variable that an op names. `is_target`: it is about to be written, so a new one need not be undef first. */
static int
name_var(pTHX_ rhei *r, state *s, op_t *o, bool is_target)
{
    const int var = o->var;
    if (var < 0) {
        give_up(aTHX_ r, "a reference that is followed");
        s->dead = TRUE;
        return 0;
    }
    if (o->private & OPpLVAL_INTRO) {
        if (r->vars[var].pad) {
            if (o->private & OPpPAD_STATE) give_up(aTHX_ r, "a state variable");
        }
        else if (r->vars[var].perls) give_up(aTHX_ r, "local %s", r->vars[var].name);
        else keep_var(aTHX_ r, s, var);
        /* a `my` clears nothing: what another sub wrote before is still there */
        if (!is_target) set(aTHX_ r, s, var, r->vars[var].pad && r->vars[var].shared ? (s->vars[var].type & ~UNDEFS) | UNSET : UNSET);
    }
    return var;
}

static items
assign_to(pTHX_ rhei *r, state *s, op_t *target, type_t t)
{
    int var;
    if (target->type != OP_PADSV && target->type != OP_RV2SV) {
        give_up(aTHX_ r, "no rule for an assignment to %s", PL_op_name[target->type]);
        return NOTHING;
    }
    var = name_var(aTHX_ r, s, target, TRUE);
    if (!s->dead) write_var(aTHX_ r, s, var, t);
    return variable(aTHX_ r, s, var);
}

/* perl gives some ops the variable to write to, in place of an assignment around them. */
static items
result(pTHX_ rhei *r, state *s, const op_t *o, type_t t)
{
    if (s->dead) return NOTHING;
    if (o->private & OPpTARGET_MY && PL_opargs[o->type] & OA_TARGLEX && o->var >= 0) {
        write_var(aTHX_ r, s, o->var, t);
        return variable(aTHX_ r, s, o->var);
    }
    return value(aTHX_ r, t);
}

static items
list_assign(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *right = o->first, *left = right ? right->sibling : NULL, *k;
    items is = right ? op(aTHX_ r, s, right) : NOTHING;
    list_t list;
    items targets = NOTHING;
    int i = 0;
    if (s->dead) return NOTHING;
    if (!left || left->type != OP_NULL || left->was != OP_LIST) { no_rule(aTHX_ r, o); return NOTHING; }
    list = list_of(r, s, is);       /* all of it is read before the first write */
    for (k = left->first; k && !r->gave_up; k = k->sibling) {
        type_t t;
        if (k->type == OP_PUSHMARK) continue;
        t = list_at(&list, i++);
        append(&targets, k->type == OP_UNDEF && !k->first ? value(aTHX_ r, t | UNDEF) : assign_to(aTHX_ r, s, k, t));
    }
    if (s->dead || r->gave_up) return NOTHING;
    is = one_of(aTHX_ r, s, (state *const *)&s, &targets, 1);
    is.first->type = INT;           /* how many there were on the right */
    return is;
}

/* Runs a test. s is then where it holds, and *no where it fails, with what each knows of the value. */
static void
test(pTHX_ rhei *r, state *s, op_t *o, bool is_defined, state **no, items *if_yes, items *if_no)
{
    items is;
    type_t t, yes_type, no_type;
    if (o->type == OP_NOT && !is_defined) {
        state *yes = NULL;
        test(aTHX_ r, s, o->first, FALSE, &yes, if_yes, if_no);
        *no = copy_state(aTHX_ r, s);
        Copy(yes, s, state_size(r), char);
        *if_yes = value(aTHX_ r, TRUE_);
        *if_no = value(aTHX_ r, FALSE_);
        return;
    }
    is = op(aTHX_ r, s, o);
    t = scalar_of(r, s, is);
    yes_type = is_defined ? t & ~UNDEFS : IF_TRUE(t);
    no_type = is_defined ? t & UNDEFS : IF_FALSE(t);
    *no = copy_state(aTHX_ r, s);
    *if_yes = *if_no = NOTHING;
    if (s->dead) return;
    if (is.last && is.last->kind == VARIABLE) {
        const int var = is.last->var;
        if (!r->vars[var].perls) { s->vars[var].type = yes_type; (*no)->vars[var].type = no_type; }
        *if_yes = variable(aTHX_ r, s, var);
        *if_no = variable(aTHX_ r, *no, var);
    }
    else {
        *if_yes = value(aTHX_ r, yes_type);
        *if_no = value(aTHX_ r, no_type);
    }
    if (!yes_type) s->dead = TRUE;
    if (!no_type) (*no)->dead = TRUE;
}

/* Two ways meet in s, which is the first of them. */
static items
ways_meet(pTHX_ rhei *r, state *s, state *other, items gave, items other_gave)
{
    state *ways[2];
    items both[2];
    ways[0] = copy_state(aTHX_ r, s);
    ways[1] = other;
    both[0] = gave;
    both[1] = other_gave;
    meet(aTHX_ r, &s, other);
    return one_of(aTHX_ r, s, ways, both, 2);
}

/* a && b, a || b, a // b, and with an assignment: b is run where the test asks for it. */
static items
logic(pTHX_ rhei *r, state *s, op_t *o)
{
    const bool is_and = o->type == OP_AND || o->type == OP_ANDASSIGN;
    const bool is_assign = o->type == OP_ANDASSIGN || o->type == OP_ORASSIGN || o->type == OP_DORASSIGN;
    op_t *a = o->first, *b = a->sibling;
    items if_yes, if_no, gave;
    state *no, *run, *skip;
    test(aTHX_ r, s, a, o->type == OP_DOR || o->type == OP_DORASSIGN, &no, &if_yes, &if_no);
    run = is_and ? s : no;
    skip = is_and ? no : s;
    if (is_assign) {
        if (!b || b->type != OP_SASSIGN || !b->first || b->first->sibling || (a->type != OP_PADSV && a->type != OP_RV2SV)
            || a->private & OPpLVAL_INTRO) {
            no_rule(aTHX_ r, o);
            return NOTHING;
        }
        gave = op(aTHX_ r, run, b->first);
        if (!run->dead) gave = assign_to(aTHX_ r, run, a, scalar_of(r, run, gave));
    }
    else gave = op(aTHX_ r, run, b);
    return is_and ? ways_meet(aTHX_ r, s, skip, gave, if_no) : ways_meet(aTHX_ r, s, run, if_yes, gave);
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

static bool
has_unstack(const op_t *body)       /* the body of a loop ends in one, and that of a bare block does not */
{
    const op_t *k;
    if (!body || body->type != OP_LINESEQ) return FALSE;
    for (k = body->first; k && k->sibling; k = k->sibling) NOOP;
    return k && k->type == OP_UNSTACK;
}

/* Goes round until nothing changes. s is the state before the loop, and then after it. cond is NULL if there is
 * none. each: what the variable `var` of a foreach may have, or NONE if it is another loop. may_skip: it may have
 * no item. */
static void
go_round(pTHX_ rhei *r, state *s, frame *f, op_t *cond, bool is_until, op_t *body, int var, type_t each, bool may_skip)
{
    const bool is_loop = has_unstack(body);
    state *top = copy_state(aTHX_ r, s), *in = NULL;
    bool grew;
    if (each && may_skip) meet(aTHX_ r, &f->last, s);
    do {
        state *turn = copy_state(aTHX_ r, top);
        grew = FALSE;
        if (each) set(aTHX_ r, turn, var, each);
        else if (cond) {
            state *no;
            items if_yes, if_no;
            test(aTHX_ r, turn, cond, FALSE, &no, &if_yes, &if_no);
            if (is_until) { state *swap = turn; turn = no; no = swap; }
            leave_to(aTHX_ r, f, &f->last, no);
        }
        grew |= meet(aTHX_ r, &in, turn);
        turn = in ? copy_state(aTHX_ r, in) : dead_state(aTHX_ r);
        if (body->type == OP_LINESEQ && body->first && !IS_STATEMENT(body->first)) {    /* a block, and then what `next` goes to */
            block_of(aTHX_ r, turn, NULL, TRUE);
            op(aTHX_ r, turn, body->first);
            unwind(aTHX_ r, turn, f->depth);
            meet(aTHX_ r, &turn, f->next);
            block_of(aTHX_ r, turn, body->first->sibling, TRUE);
        }
        else {
            if (body->type == OP_LINESEQ) block_of(aTHX_ r, turn, body->first, TRUE);
            else op(aTHX_ r, turn, body);
            unwind(aTHX_ r, turn, f->depth);
            meet(aTHX_ r, &turn, f->next);
        }
        grew |= meet(aTHX_ r, &in, f->redo);
        if (is_loop) grew |= meet(aTHX_ r, &top, turn);
        if (!is_loop || each) meet(aTHX_ r, &f->last, turn);
    } while (grew && !r->gave_up);
    if (f->last) Copy(f->last, s, state_size(r), char);
    else s->dead = TRUE;
}

/* A test and a body, if that is what o is: null(and(test, body)), or `or` for an until */
static op_t *
loop_test(op_t *o)
{
    op_t *l = o && o->type == OP_NULL && !o->was ? o->first : o;
    return l && (l->type == OP_AND || l->type == OP_OR) && l->first && has_unstack(l->first->sibling) ? l : NULL;
}

static items
loop(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *enter = o->first, *rest = enter ? enter->sibling : NULL, *l = loop_test(rest);
    const int depth = DEPTH(s);
    type_t each = NONE;
    bool may_skip = FALSE;
    frame f;
    if (!rest) { no_rule(aTHX_ r, o); return NOTHING; }
    Zero(&f, 1, frame);
    f.kind = IN_LOOP;
    f.label = r->label;
    if (enter->type == OP_ENTERITER) {
        op_t *k = enter->first;
        bool is_range;
        items is = NOTHING;
        const item *i;
        list_t list;
        while (k && (k->type != OP_NULL || k->was != OP_LIST)) k = k->sibling;
        if (!k || !l || enter->var < 0) { no_rule(aTHX_ r, enter); return NOTHING; }
        if (l->first->targ) { give_up(aTHX_ r, "a foreach with several variables"); return NOTHING; }
        is = op(aTHX_ r, s, k);
        if (s->dead) return NOTHING;
        for (i = is.first; i; i = i->next)
            if (i->kind == VARIABLE || i->held) { give_up(aTHX_ r, "a foreach over variables"); return NOTHING; }
        list = list_of(r, s, is);
        for (k = k->first; k && k->type == OP_PUSHMARK; k = k->sibling) NOOP;
        is_range = enter->flags & OPf_STACKED && k && k->sibling;       /* (one array is stacked too) */
        each = !is_range ? list_any(&list) : list_any(&list) & ~(WHOLE | FLOAT) ? INT | STR : INT;      /* 'a' .. 'e' */
        if (r->vars[enter->var].perls) { give_up(aTHX_ r, "a foreach with %s", r->vars[enter->var].name); return NOTHING; }
        if (r->vars[enter->var].pad && r->vars[enter->var].shared && !(enter->private & OPpLVAL_INTRO)) {
            give_up(aTHX_ r, "a foreach with a variable that another sub sees");
            return NOTHING;
        }
        may_skip = is_range || !list.always;
        if (!each) return NOTHING;      /* for () */
        if (is_range) may_die(aTHX_ r, s);      /* its ends may be too large */
        keep_var(aTHX_ r, s, enter->var);
    }
    else if (enter->type != OP_ENTERLOOP) { no_rule(aTHX_ r, enter); return NOTHING; }
    f.up = r->frame;
    f.depth = DEPTH(s);
    r->frame = &f;
    go_round(aTHX_ r, s, &f, l && !each ? l->first : NULL, l && l->type == OP_OR, l ? l->first->sibling : rest, enter->var, each, may_skip);
    r->frame = f.up;
    unwind(aTHX_ r, s, depth);
    return s->dead ? NOTHING : anything(aTHX_ r);
}

/* A statement with `while` or `until` after it is a loop, but `last` does not leave it. With a do block the body
 * comes first, and the op that starts there is not in the tree. So both ways in are open. */
static items
modifier(pTHX_ rhei *r, state *s, op_t *l)
{
    state *before = copy_state(aTHX_ r, s), *after = NULL;
    bool grew;
    do {
        state *turn = copy_state(aTHX_ r, before), *no;
        items if_yes, if_no;
        test(aTHX_ r, turn, l->first, FALSE, &no, &if_yes, &if_no);
        if (l->type == OP_OR) { state *swap = turn; turn = no; no = swap; }
        meet(aTHX_ r, &after, no);
        meet(aTHX_ r, &turn, before);
        block_of(aTHX_ r, turn, l->first->sibling->first, TRUE);
        grew = meet(aTHX_ r, &before, turn);
    } while (grew && !r->gave_up);
    if (!after) { s->dead = TRUE; return NOTHING; }
    Copy(after, s, state_size(r), char);
    return anything(aTHX_ r);
}

/* A return, or the end of a sub or an eval. The values are read before the scopes inside are left. */
static void
leave_with(pTHX_ rhei *r, frame *f, state *s, items is)
{
    list_t list;
    if (s->dead) return;
    list = list_of(r, s, is);
    f->list = f->gives ? list_join(&f->list, &list) : list;
    f->scalar |= scalar_of(r, s, is);
    f->gives = TRUE;
    leave_to(aTHX_ r, f, &f->out, s);
    s->dead = TRUE;
}

static items
eval_block(pTHX_ rhei *r, state *s, op_t *o)
{
    static const list_t none = { { 0 }, 0, 0, 0 };
    items is;
    item *i;
    frame f;
    Zero(&f, 1, frame);
    f.kind = EVAL;
    f.up = r->frame;
    f.depth = DEPTH(s);
    r->frame = &f;
    is = statements(aTHX_ r, s, o->first);
    leave_with(aTHX_ r, &f, s, is);
    r->frame = f.up;
    meet(aTHX_ r, &s, f.out);
    meet(aTHX_ r, &s, f.dies);
    if (s->dead) return NOTHING;
    is = NOTHING;
    i = add_item(aTHX_ r, &is);
    i->kind = SOME;
    i->type = f.scalar;
    i->list = f.list;
    if (f.dies) {
        i->type |= UNDEF;
        if (f.gives) i->list = list_join(&f.list, &none);
    }
    return is;
}

/* last, next, redo and return go to a frame of the same sub. */
static items
jump(pTHX_ rhei *r, state *s, op_t *o)
{
    frame *f = r->frame;
    items is = NOTHING;
    if (o->type == OP_RETURN) {
        is = all_of(aTHX_ r, s, o->first);
        while (f->kind == IN_LOOP) f = f->up;
        if (f->kind == DEFER) give_up(aTHX_ r, "return leaves the defer block");
        else leave_with(aTHX_ r, f, s, is);
    }
    else {
        if (o->flags & (OPf_STACKED | OPf_KIDS)) {
            give_up(aTHX_ r, "no rule for %s with a name that is computed", PL_op_name[o->type]);
            return NOTHING;
        }
        if (f->kind == EVAL && r->fatal) may_die(aTHX_ r, s);
        while (f->kind == EVAL || (f->kind == IN_LOOP && o->label && (!f->label || strNE(f->label, o->label)))) f = f->up;
        if (f->kind != IN_LOOP) give_up(aTHX_ r, "%s leaves the %s", PL_op_name[o->type], f->kind == SUB ? "sub" : "defer block");
        else leave_to(aTHX_ r, f, o->type == OP_LAST ? &f->last : o->type == OP_NEXT ? &f->next : &f->redo, s);
    }
    s->dead = TRUE;
    return NOTHING;
}

/* ---- calls */

/* What a call of `sub` may write to a variable, by itself or through the subs that it calls. Its own lexicals are
 * new in each call, so here->owner does not see them written. */
static void
written_by(rhei *r, state *s, const sub_t *sub, char *seen)
{
    const sub_t *other;
    int i;
    if (seen[sub->index]) return;
    seen[sub->index] = 1;
    for (i = 0; i < r->nvars; i++)
        if (sub->writes[i] && (r->vars[i].gv || (r->vars[i].shared && !(r->vars[i].owner == sub->index && sub == r->here)))) {
            s->vars[i].type |= sub->writes[i];
            s->vars[i].stamp = ++r->stamp;
        }
    for (other = r->subs; other; other = other->next)
        if (sub->calls[other->index]) written_by(r, s, other, seen);
}

static items
call(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *k = o->first, *what = NULL, *first, *last;
    sub_t *sub, *found = NULL;
    CV *cv;
    GV *gv;
    items *is, gives = NOTHING;
    int i;
    if (k && k->type == OP_NULL && k->was == OP_LIST) k = k->first;
    for (last = k; last && last->sibling; last = last->sibling) NOOP;
    if (last && last->type == OP_NULL && last->was == OP_RV2CV && last->first && last->first->type == OP_GV)
        what = last->first;
    if (!what || !what->callee) { give_up(aTHX_ r, "a call of what is not the name of a sub"); return NOTHING; }
    cv = isGV_with_GP(what->callee) ? GvCV((GV *)what->callee) : (CV *)what->callee;
    gv = cv ? CvGV(cv) : (GV *)what->callee;

    first = k;
    is = TAKE(&r->scratch, kids(k), items);
    for (i = 0; k != last; k = k->sibling, i++) is[i] = op(aTHX_ r, s, k);
    if (s->dead) return NOTHING;
    for (k = first, i = 0; k != last; k = k->sibling, i++) {        /* the call gets the variables, as they are now */
        const list_t list = list_of(r, s, is[i]);
        if (k->type != OP_PUSHMARK) k->has |= list_any(&list);
    }
    for (sub = r->subs; sub; sub = sub->next)       /* the last one, if its address was in use before */
        if (cv && !CvISXSUB(cv) && CvROOT(cv) && sub->root == CvROOT(cv) && strEQ(SvPVX(sub->name), GvNAME(CvGV(cv)))) found = sub;
    if (!found) {
        if (o->asked) return anything(aTHX_ r);     /* it only marks a place */
        give_up(aTHX_ r, "a call of %s::%s, which is no sub of this program", HvNAME(GvSTASH(gv)), GvNAME(gv));
        return NOTHING;
    }
    may_die(aTHX_ r, s);
    if (!r->here->calls[found->index]) {
        r->here->calls[found->index] = 1;
        r->changed = TRUE;
    }
    {
        char *seen = TAKE(&r->scratch, r->nsubs, char);
        written_by(r, s, found, seen);
    }
    may_die(aTHX_ r, s);
    if (!found->gives) s->dead = TRUE;              /* it has not come back so far */
    else {
        item *one = add_item(aTHX_ r, &gives);
        one->kind = SOME;
        one->type = found->scalar;
        one->list = found->list;
    }
    return gives;
}

/* ---- operators that take values */

static items
binary(pTHX_ rhei *r, state *s, op_t *o, bool is_string)
{
    op_t *a = o->first, *b = a ? a->sibling : NULL;
    const type_t bad = is_string ? NOT_A_STRING : NOT_A_NUMBER, may = is_string ? MAYBE_STRING : MAYBE_NUMBER;
    /* (a.b).c is stacked too, but writes to nothing that has a name */
    const bool is_assign = o->flags & OPf_STACKED && a && a->flags & OPf_MOD;
    const bool from_undef = is_assign && (o->type == OP_ADD || o->type == OP_SUBTRACT || o->type == OP_CONCAT
                                          || o->type == OP_I_ADD || o->type == OP_I_SUBTRACT);
    items is_a, is_b;
    type_t ta, tb, t;
    if (!b) { no_rule(aTHX_ r, o); return NOTHING; }
    is_a = op(aTHX_ r, s, a);
    is_b = op(aTHX_ r, s, b);
    if (s->dead) return NOTHING;
    ta = scalar_of(r, s, is_a);
    takes(a, o, ta, from_undef ? bad & ~UNDEFS : bad, may);
    if (!is_string) converted(r, s, is_a);
    tb = scalar_of(r, s, is_b);
    if (!is_string) converted(r, s, is_b);
    takes(b, o, tb, bad, may);
    t = sum_of(o->type, ta, tb);
    if (!is_assign) return result(aTHX_ r, s, o, t);
    if (is_a.last->kind != VARIABLE) { give_up(aTHX_ r, "%s with = to no variable", PL_op_name[o->type]); return NOTHING; }
    write_var(aTHX_ r, s, is_a.last->var, t);
    return variable(aTHX_ r, s, is_a.last->var);
}

static items
step(pTHX_ rhei *r, state *s, op_t *o, bool is_up, bool is_post)
{
    const items is = op(aTHX_ r, s, o->first);
    type_t t;
    if (s->dead) return NOTHING;
    if (!is.last || is.last->kind != VARIABLE) { give_up(aTHX_ r, "%s of no variable", PL_op_name[o->type]); return NOTHING; }
    t = scalar_of(r, s, is);
    takes(o->first, o, t, REFS, MAYBE_NUMBER);     /* perl does not warn about a string here */
    write_var(aTHX_ r, s, is.last->var, step_of(t, is_up, FALSE));
    if (!is_post) return variable(aTHX_ r, s, is.last->var);
    return result(aTHX_ r, s, o, is_up && t & UNDEFS ? (t & ~UNDEFS) | INT : t);
}

/* All strings that are joined in one expression are one op, which may write the result to a variable. */
static items
join_strings(pTHX_ rhei *r, state *s, op_t *o)
{
    const bool is_append = cBOOL(o->private & OPpMULTICONCAT_APPEND), has_target = cBOOL(o->flags & OPf_STACKED);
    op_t *k, *target = NULL;
    items *is = TAKE(&r->scratch, kids(o->first), items);
    int i;
    for (k = o->first, i = 0; k; k = k->sibling, i++) {
        if (k->type == OP_NULL && !k->first) continue;       /* a constant, which is in the op now */
        if (has_target && (is_append ? k == o->first : !k->sibling)) { target = k; continue; }
        if (k->type == OP_NULL && k->was == OP_PADSV) continue;
        is[i] = op(aTHX_ r, s, k);
        if (s->dead) return NOTHING;
    }
    for (k = o->first, i = 0; k; k = k->sibling, i++)       /* all are there before the first is read */
        if (is[i].last) takes(k, o, scalar_of(r, s, is[i]), NOT_A_STRING, MAYBE_STRING);
    if (!target) return result(aTHX_ r, s, o, STR);
    if (is_append) takes(target, o, target->var < 0 ? NONE : read_var(r, s, target->var), REFS, MAYBE_STRING);
    return assign_to(aTHX_ r, s, target, STR);
}

static items
print(pTHX_ rhei *r, state *s, op_t *o)
{
    op_t *k = o->first, *first;
    items *is;
    int i;
    if (k && k->type == OP_PUSHMARK) k = k->sibling;
    if (o->flags & OPf_STACKED) {                             /* a handle comes first */
        if (!k || k->type != OP_RV2GV || !k->first || k->first->type != OP_GV) {
            give_up(aTHX_ r, "%s to a handle that is computed", PL_op_name[o->type]);
            return NOTHING;
        }
        if (!isGV_with_GP(k->first->callee) || !GvIO((GV *)k->first->callee) || !IoOFP(GvIOp((GV *)k->first->callee))) {
            give_up(aTHX_ r, "%s to %s, which is not open for that", PL_op_name[o->type],
                    isGV_with_GP(k->first->callee) ? GvNAME((GV *)k->first->callee) : "a handle");
            return NOTHING;
        }
        k = k->sibling;
    }
    first = k;
    is = TAKE(&r->scratch, kids(k), items);
    for (i = 0; k; k = k->sibling, i++) is[i] = op(aTHX_ r, s, k);
    if (s->dead) return NOTHING;
    for (k = first, i = 0; k; k = k->sibling, i++) {        /* print gets the variables, as they are now */
        const list_t list = list_of(r, s, is[i]);
        takes(k, o, list_any(&list) | (list.always ? NONE : DUAL), NOT_A_STRING, MAYBE_STRING);
    }
    return value(aTHX_ r, TRUE_ | UNDEF);
}

/* ---- one op */

static items
rule(pTHX_ rhei *r, state *s, op_t *o)
{
    items is;
    type_t t;
    Size_t i;
    op_t *k = o->first;
    switch (o->type) {
    case OP_PUSHMARK: case OP_ENTER: case OP_UNSTACK: case OP_STUB: case OP_NEXTSTATE: case OP_DBSTATE:
        return NOTHING;
    case OP_NULL:
        if (loop_test(o)) return modifier(aTHX_ r, s, loop_test(o));
        switch (o->was) {
        case OP_CONST: case OP_PUSHMARK: case OP_NEXTSTATE: case OP_DBSTATE: case OP_STUB:
            if (k) break;
            return NOTHING;
        case OP_SCOPE: case OP_LINESEQ:
            return statements(aTHX_ r, s, k);
        case OP_NULL: case OP_LIST: case OP_NOT:     /* a test may be turned round in place of its `not` */
            return all_of(aTHX_ r, s, k);
        default:
            break;
        }
        break;
    case OP_LIST:
        return all_of(aTHX_ r, s, k);
    case OP_LEAVE: case OP_SCOPE: case OP_LINESEQ:
        return block_of(aTHX_ r, s, k, o->type != OP_SCOPE);
    case OP_LEAVELOOP:
        return loop(aTHX_ r, s, o);
    case OP_LEAVETRY:
        return eval_block(aTHX_ r, s, o);
    case OP_PUSHDEFER: {
        undo *u;
        if (!k || o->private) break;                 /* (a `finally` block is one too) */
        u = TAKE(&r->scratch, 1, undo);
        u->next = s->undo;
        u->depth = DEPTH(s) + 1;
        u->var = -1;
        u->block = k;
        s->undo = u;
        return anything(aTHX_ r);
    }
    case OP_LAST: case OP_NEXT: case OP_REDO: case OP_RETURN:
        return jump(aTHX_ r, s, o);
    case OP_DIE:
        is = all_of(aTHX_ r, s, k);
        may_die(aTHX_ r, s);
        s->dead = TRUE;
        return NOTHING;
    case OP_EXIT:                                    /* no eval catches it, and the defer blocks of each caller run */
        if (r->defers) { give_up(aTHX_ r, "exit in a program with a defer block"); return NOTHING; }
        is = all_of(aTHX_ r, s, k);
        if (k && !s->dead) {
            takes(k, o, scalar_of(r, s, is), NOT_A_NUMBER, MAYBE_NUMBER);
            may_die(aTHX_ r, s);
        }
        s->dead = TRUE;
        return NOTHING;

    case OP_CONST:
        if (o->constant & REFS) { give_up(aTHX_ r, "a constant that is a reference"); return NOTHING; }
        return value(aTHX_ r, o->constant == UNDEF ? UNSET : o->constant);
    case OP_UNDEF:
        if (k || o->var >= 0) { give_up(aTHX_ r, "undef of a variable"); return NOTHING; }
        return value(aTHX_ r, UNSET);
    case OP_EMPTYAVHV:
        if (o->private & OPpTARGET_MY && o->private & OPpPAD_STATE) { give_up(aTHX_ r, "a state variable"); return NOTHING; }
        t = o->private & OPpEMPTYAVHV_IS_HV ? HREF : AREF;
        if (!(o->private & OPpTARGET_MY)) return value(aTHX_ r, t);
        write_var(aTHX_ r, s, o->var, t);
        return variable(aTHX_ r, s, o->var);
    case OP_ANONLIST: case OP_ANONHASH:
        all_of(aTHX_ r, s, k);
        return s->dead ? NOTHING : value(aTHX_ r, o->type == OP_ANONHASH ? HREF : AREF);
    case OP_ANONCODE:
        return value(aTHX_ r, CREF);
    case OP_RV2AV:                                   /* only @ARGV: any number of strings */
        if (!k || k->type != OP_GV || !k->callee || (GV *)k->callee != PL_argvgv || o->private & OPpLVAL_INTRO) break;
        is = value(aTHX_ r, INT);
        is.last->kind = SOME;
        is.last->list.rest = STR;
        for (i = 0; i < av_count(GvAVn(PL_argvgv)); i++) {   /* a module may have put something there */
            SV **sv = av_fetch(GvAVn(PL_argvgv), i, 0);
            is.last->list.rest |= sv ? type_of(aTHX_ *sv) : UNDEF;
        }
        return is;

    case OP_PADSV: case OP_RV2SV: {
        const int var = name_var(aTHX_ r, s, o, FALSE);
        return s->dead ? NOTHING : variable(aTHX_ r, s, var);
    }
    case OP_SASSIGN:
        if (!k || !k->sibling || o->private & OPpASSIGN_BACKWARDS) break;
        is = op(aTHX_ r, s, k);
        return s->dead ? NOTHING : assign_to(aTHX_ r, s, k->sibling, scalar_of(r, s, is));
    case OP_AASSIGN:
        return list_assign(aTHX_ r, s, o);
    case OP_AND: case OP_OR: case OP_DOR: case OP_ANDASSIGN: case OP_ORASSIGN: case OP_DORASSIGN:
        return logic(aTHX_ r, s, o);
    case OP_COND_EXPR:
        return choose(aTHX_ r, s, o);
    case OP_NOT:
        is = op(aTHX_ r, s, k);
        t = scalar_of(r, s, is);
        return s->dead ? NOTHING : value(aTHX_ r, (IF_FALSE(t) ? TRUE_ : NONE) | (IF_TRUE(t) ? FALSE_ : NONE));
    case OP_SCALAR:
        is = op(aTHX_ r, s, k);
        return s->dead ? NOTHING : value(aTHX_ r, scalar_of(r, s, is));
    case OP_ENTERSUB:
        return call(aTHX_ r, s, o);

    case OP_ADD: case OP_SUBTRACT: case OP_MULTIPLY: case OP_DIVIDE: case OP_MODULO: case OP_POW:
    case OP_I_ADD: case OP_I_SUBTRACT: case OP_I_MULTIPLY: case OP_I_DIVIDE: case OP_I_MODULO:
    case OP_LT: case OP_GT: case OP_LE: case OP_GE: case OP_EQ: case OP_NE: case OP_NCMP:
    case OP_I_LT: case OP_I_GT: case OP_I_LE: case OP_I_GE: case OP_I_EQ: case OP_I_NE: case OP_I_NCMP:
        return binary(aTHX_ r, s, o, FALSE);
    case OP_CONCAT: case OP_SLT: case OP_SGT: case OP_SLE: case OP_SGE: case OP_SEQ: case OP_SNE: case OP_SCMP:
        return binary(aTHX_ r, s, o, TRUE);
    case OP_PREINC: case OP_I_PREINC:
        return step(aTHX_ r, s, o, TRUE, FALSE);
    case OP_PREDEC: case OP_I_PREDEC:
        return step(aTHX_ r, s, o, FALSE, FALSE);
    case OP_POSTINC: case OP_I_POSTINC:
        return step(aTHX_ r, s, o, TRUE, TRUE);
    case OP_POSTDEC: case OP_I_POSTDEC:
        return step(aTHX_ r, s, o, FALSE, TRUE);
    case OP_NEGATE: case OP_I_NEGATE:
        is = op(aTHX_ r, s, k);
        if (s->dead) return NOTHING;
        t = scalar_of(r, s, is);
        takes(k, o, t, NOT_A_NUMBER & ~WORD, MAYBE_NUMBER);
        t = step_of(t, FALSE, TRUE);
        if (o->type == OP_I_NEGATE && t & FLOAT) t = (t & ~FLOAT) | INT;
        return result(aTHX_ r, s, o, t);
    case OP_STRINGIFY:
        while (k && k->type == OP_NULL && !k->first) k = k->sibling;
        if (!k || k->sibling) break;
        is = op(aTHX_ r, s, k);
        if (s->dead) return NOTHING;
        takes(k, o, scalar_of(r, s, is), NOT_A_STRING, MAYBE_STRING);
        return result(aTHX_ r, s, o, STR);
    case OP_MULTICONCAT:
        return join_strings(aTHX_ r, s, o);
    case OP_PRINT: case OP_SAY:
        return print(aTHX_ r, s, o);
    default:
        break;
    }
    no_rule(aTHX_ r, o);
    return NOTHING;
}

/* Ops that only pass control or a value on. Any other may die, which matters in an eval. */
static bool
is_safe(OPCODE type)
{
    switch (type) {
    case OP_NULL: case OP_LIST: case OP_PUSHMARK: case OP_ENTER: case OP_UNSTACK: case OP_STUB: case OP_NEXTSTATE: case OP_DBSTATE:
    case OP_LEAVE: case OP_SCOPE: case OP_LINESEQ: case OP_LEAVELOOP: case OP_LEAVETRY: case OP_PUSHDEFER: case OP_LAST:
    case OP_NEXT: case OP_REDO: case OP_RETURN: case OP_DIE: case OP_EXIT: case OP_CONST: case OP_UNDEF: case OP_EMPTYAVHV: case OP_ANONCODE:
    case OP_RV2AV: case OP_PADSV: case OP_RV2SV: case OP_SASSIGN: case OP_AASSIGN: case OP_AND: case OP_OR: case OP_DOR:
    case OP_ANDASSIGN: case OP_ORASSIGN: case OP_DORASSIGN: case OP_COND_EXPR: case OP_NOT: case OP_SCALAR:
    case OP_ENTERSUB:               /* (it says so itself, unless it only marks a place) */
        return TRUE;
    default:
        return FALSE;
    }
}

static items
op(pTHX_ rhei *r, state *s, op_t *o)
{
    items is = NOTHING;
    if (r->scratch && r->scratch->all > MOST_SCRATCH) give_up(aTHX_ r, "it takes too much memory to read");
    if (r->gave_up) s->dead = TRUE;
    if (s->dead || !o) return is;
    if (o->line) { r->line = o->line; r->file = o->file; }
    if (!is_safe(o->type)) may_die(aTHX_ r, s);
    is = rule(aTHX_ r, s, o);
    if (r->gave_up) s->dead = TRUE;
    if (s->dead) return NOTHING;
    if (!is_safe(o->type)) may_die(aTHX_ r, s);
    return is;
}

/* ---- the whole program */

/* Who names which variable, and which calls are asked about. */
static void
look_through(pTHX_ rhei *r, sub_t *sub, op_t *o, int *named_by)
{
    op_t *k;
    if (o->var >= 0) {
        var_t *v = &r->vars[o->var];
        if (named_by[o->var] >= 0 && named_by[o->var] != sub->index) v->shared = TRUE;
        named_by[o->var] = sub->index;
        if (v->pad && o->private & OPpLVAL_INTRO) v->owner = sub->index;
        if (v->gv && o->private & OPpLVAL_INTRO) v->hides = TRUE;
        if (o->type == OP_ENTERITER) v->loops = v->hides = TRUE;
    }
    if (o->type == OP_PUSHDEFER) r->defers = TRUE;
    if (o->type == OP_ENTERSUB) {
        op_t *last = o->first;
        if (last && last->type == OP_NULL && last->was == OP_LIST) last = last->first;
        while (last && last->sibling) last = last->sibling;
        if (last && last->first && last->first->type == OP_GV && last->first->callee) {
            SV *what = last->first->callee;
            GV *gv = isGV_with_GP(what) ? (GV *)what : CvGV((CV *)what);
            SSize_t i;
            for (i = 0; i <= av_top_index(r->asked); i++)
                if (strEQ(GvNAME(gv), SvPV_nolen(*av_fetch(r->asked, i, 0)))) o->asked = TRUE;
        }
    }
    for (k = o->first; k; k = k->sibling) look_through(aTHX_ r, sub, k, named_by);
}

static void
look_at_vars(pTHX_ rhei *r)
{
    int i, k;
    /* code of a module that perl runs later, between any two ops */
    if (PL_warnhook || PL_diehook) give_up(aTHX_ r, "a handler in %%SIG");
    for (i = 0; PL_psig_ptr && i < SIG_SIZE; i++)
        if (PL_psig_ptr[i]) give_up(aTHX_ r, "a handler in %%SIG");
    if (PL_initav && av_count(PL_initav)) give_up(aTHX_ r, "an INIT block");
    if (PL_main_root && PL_checkav && av_count(PL_checkav)) give_up(aTHX_ r, "a CHECK block");
    for (i = 0; i < r->nvars; i++) {
        var_t *v = &r->vars[i];
        v->first = UNDEF;
        r->line = v->line;
        if (v->gv) {
            const char *name = GvNAME(v->gv);
            SV *sv = GvSV(v->gv);
            if (sv && SvTYPE(sv) >= SVt_PVMG && mg_find(sv, PERL_MAGIC_tiedscalar)) give_up(aTHX_ r, "%s, which is tied", v->name);
            v->perls = (GvSTASH(v->gv) == PL_defstash && (U8)name[0] < 128 && !isIDFIRST_A(name[0])) || (sv && SvMAGICAL(sv));
            if (v->perls) continue;
            if (GvIMPORTED_SV(v->gv)) give_up(aTHX_ r, "%s, which is imported", v->name);
            for (k = 0; k < i; k++)
                if (r->vars[k].gv && (GvGP(r->vars[k].gv) == GvGP(v->gv) || (sv && GvSV(r->vars[k].gv) == sv)))
                    give_up(aTHX_ r, "%s, which has another name too", v->name);
            if (sv && SvREADONLY(sv)) give_up(aTHX_ r, "%s, which cannot be written", v->name);
            v->first = type_of(aTHX_ sv);
            if (v->first & REFS) give_up(aTHX_ r, "%s, which had a reference before the program ran", v->name);
        }
    }
}

static void
read_sub(pTHX_ rhei *r, sub_t *sub)
{
    state *s;
    frame f;
    items is;
    int i;
    r->here = sub;
    r->line = sub->line;
    r->file = sub->file;
    r->label = NULL;
    Zero(&f, 1, frame);
    f.kind = SUB;
    r->frame = &f;
    s = (state *)take(aTHX_ &r->scratch, state_size(r));
    for (i = 0; i < r->nvars; i++) s->vars[i].type = sub->is_main ? r->vars[i].first : whole(r, i);
    /* (leavesub, and the leave around the main program, are scopes that end with the sub) */
    is = statements(aTHX_ r, s, sub->tree->type == OP_LEAVESUB && sub->tree->first && sub->tree->first->type == OP_LINESEQ
                                    ? sub->tree->first->first : sub->tree->first);
    leave_with(aTHX_ r, &f, s, is);
    r->frame = NULL;
    if (f.gives) {
        const list_t list = sub->gives ? list_join(&sub->list, &f.list) : f.list;
        if (!sub->gives || (sub->scalar | f.scalar) != sub->scalar || memNE(&list, &sub->list, sizeof(list_t))) r->changed = TRUE;
        sub->gives = TRUE;
        sub->scalar |= f.scalar;
        sub->list = list;
    }
    give_back(&r->scratch);
}

static void
follow(pTHX_ rhei *r)
{
    sub_t *sub;
    int *named_by, i;
    look_at_vars(aTHX_ r);
    if (r->gave_up) return;
    named_by = TAKE(&r->memory, r->nvars + 1, int);
    for (i = 0; i < r->nvars; i++) named_by[i] = -1;
    for (sub = r->subs; sub; sub = sub->next) {
        sub->writes = TAKE(&r->memory, r->nvars + 1, type_t);
        sub->calls = TAKE(&r->memory, r->nsubs, char);
        look_through(aTHX_ r, sub, sub->tree, named_by);
        if (sub->tree->type != OP_LEAVESUB && sub->tree->type != OP_LEAVE) {
            r->line = sub->line;
            r->file = sub->file;
            no_rule(aTHX_ r, sub->tree);
        }
    }
    do {
        r->changed = FALSE;
        for (sub = r->subs; sub && !r->gave_up; sub = sub->next) read_sub(aTHX_ r, sub);
    } while (r->changed && !r->gave_up);
}

/* ---- the answer */

static void
say_what(pTHX_ rhei *r, const op_t *k, type_t t, bool is_certain)
{
    const char *name = k->var >= 0 && (k->type == OP_PADSV || k->type == OP_RV2SV) ? r->vars[k->var].name : "";
    const char *how = is_certain ? "certain" : "possible", *space = *name ? " " : "";
    const char *desc = PL_op_desc[k->taker->type];
    SV *what = sv_newmortal();
    if (t & UNDEFS) sv_setpvf(what, "Use of uninitialized value%s%s in %s", space, name, desc);
    else if (t & WORD) sv_setpvf(what, "Argument%s%s isn't numeric in %s", space, name, desc);
    else sv_setpvf(what, "Reference%s%s used as a %s in %s", space, name, k->may & STR ? "number" : "string", desc);
    PerlIO_printf(Perl_error_log, "%s: %" SVf " at %s line %" LINE_Tf ".\n", how, SVfARG(what), k->taker->file, k->taker->line);
}

/* The findings under o, in the order of the program. Certain: no value that can be there fits. Possible: one of
 * those that the program itself writes does not. */
static int
answer_for(pTHX_ rhei *r, op_t *o)
{
    int n = 0;
    op_t *k;
    for (k = o->first; k; k = k->sibling) {
        n += answer_for(aTHX_ r, k);
        if (k->taker && k->has) {
            const type_t bad = k->has & k->bad;
            if (bad && bad == k->has) { say_what(aTHX_ r, k, bad, TRUE); n++; }
            else if (bad & (UNSET | WORD | AREF | HREF | CREF)) { say_what(aTHX_ r, k, bad & (UNSET | WORD | AREF | HREF | CREF), FALSE); n++; }
        }
    }
    if (o->asked) {
        SV *types = newSVpvs_flags("", SVs_TEMP);
        op_t *what;
        k = o->first;
        if (k->type == OP_NULL && k->was == OP_LIST) k = k->first;
        for (; k->sibling; k = k->sibling)
            if (k->type != OP_PUSHMARK) Perl_sv_catpvf(aTHX_ types, "%s%" SVf, SvCUR(types) ? ", " : "", SVfARG(show(aTHX_ k->has)));
        what = k->first;
        PerlIO_printf(Perl_error_log, "%s(%" SVf ") at %s line %" LINE_Tf ".\n",
                      GvNAME(isGV_with_GP(what->callee) ? (GV *)what->callee : CvGV((CV *)what->callee)), SVfARG(types), o->file, o->line);
    }
    return n;
}

/* 0: types OK. 1: something was found. 2: not checked. */
static int
answer(pTHX_ rhei *r)
{
    int n = 0;
    ENTER;
    SAVETMPS;
    if (!r->gave_up) follow(aTHX_ r);
    if (r->gave_up)
        PerlIO_printf(Perl_error_log, "%s types not checked: %" SVf ".\n", PL_origfilename, SVfARG(r->gave_up));
    else {
        sub_t *sub;
        for (sub = r->subs; sub; sub = sub->next) n += answer_for(aTHX_ r, sub->tree);
        if (!n) PerlIO_printf(Perl_error_log, "%s types OK\n", PL_origfilename);
    }
    n = r->gave_up ? 2 : n ? 1 : 0;
    FREETMPS;
    LEAVE;
    return n;
}

/* ---- the hook */

#define MY_CXT_KEY "Devel::Rhei::_guts" XS_VERSION
typedef struct {
    rhei *program;                  /* NULL before `use` and after the answer */
    peep_t original;
    CV *at_check;
} my_cxt_t;
START_MY_CXT

static void
finish(pTHX_ rhei *r)
{
    int i;
    give_back(&r->memory);
    give_back(&r->scratch);
    for (i = 0; i < r->nvars; i++)
        if (r->vars[i].pad) PadnameREFCNT_dec(r->vars[i].pad);
    Safefree(r->vars);
    SvREFCNT_dec(r->keep);
    SvREFCNT_dec(r->asked);
    SvREFCNT_dec(r->gave_up);
    Safefree(r);
}

static void rhei_peep(pTHX_ OP *start);

/* Once, when the program has compiled. With -c the answer is the status of perl too. */
static void
conclude(pTHX)
{
    dMY_CXT;
    rhei *r = MY_CXT.program;
    int status;
    dSAVE_ERRNO;
    if (!r) return;
    MY_CXT.program = NULL;
    if (PL_peepp == rhei_peep) PL_peepp = MY_CXT.original;
    status = answer(aTHX_ r);
    finish(aTHX_ r);
    RESTORE_ERRNO;
    if (PL_minus_c && status) my_exit(status);
}

/* perl calls this for each sub that has compiled and for the main program, but also for a list of constants or the
 * code in a pattern. What a `require` or a string eval compiles is no part of the program. */
static void
rhei_peep(pTHX_ OP *start)
{
    dMY_CXT;
    rhei *r = MY_CXT.program;
    if (r && !PL_in_eval && PL_compcv && !(PL_parser && PL_parser->error_count)) {
        if (CvROOT(PL_compcv)) capture(aTHX_ r, PL_compcv, CvROOT(PL_compcv), FALSE);
        else if (PL_main_root) {
            if (PL_checkav && AvFILLp(PL_checkav) >= 0 && AvARRAY(PL_checkav)[AvFILLp(PL_checkav)] == (SV *)MY_CXT.at_check)
                SvREFCNT_dec(av_pop(PL_checkav));       /* it would empty $@ */
            capture(aTHX_ r, PL_compcv, PL_main_root, TRUE);
            conclude(aTHX);
        }
    }
    MY_CXT.original(aTHX_ start);
}

static void
at_exit(pTHX_ void *unused)
{
    dMY_CXT;
    PERL_UNUSED_ARG(unused);
    if (MY_CXT.program) finish(aTHX_ MY_CXT.program);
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
    if (MY_CXT.program) for (i = 1; i < items; i++) av_push(MY_CXT.program->asked, newSVsv(ST(i)));
    if (PL_phase != PERL_PHASE_START || MY_CXT.program) XSRETURN_EMPTY;
    Newxz(r, 1, rhei);
    r->last_sub = &r->subs;
    r->keep = newAV();
    r->asked = newAV();
    for (i = 1; i < items; i++) av_push(r->asked, newSVsv(ST(i)));
    if (CopLINE(PL_curcop)) {       /* it is 0 for -M */
        r->line = CopLINE(PL_curcop);
        give_up(aTHX_ r, "it was loaded when part of the program had been read, so use -MDevel::Rhei");
    }
    MY_CXT.program = r;
    MY_CXT.original = PL_peepp;
    PL_peepp = rhei_peep;
    Perl_call_atexit(aTHX_ at_exit, NULL);
    /* a program that has nothing but subs has no main program for perl to optimise */
    MY_CXT.at_check = get_cv("Devel::Rhei::_at_check", 0);
    if (!PL_checkav) PL_checkav = newAV();
    av_push(PL_checkav, SvREFCNT_inc((SV *)MY_CXT.at_check));

void
_at_check()
  CODE:
    /* perl runs CHECK blocks after an error or an exit too, and is then in the middle of a sub or has a status */
    if (!PL_compcv && !PL_statusvalue) conclude(aTHX);

#ifdef USE_ITHREADS

void
CLONE(...)
  CODE:
    PERL_UNUSED_VAR(items);
    MY_CXT_CLONE;
    MY_CXT.program = NULL;

#endif
