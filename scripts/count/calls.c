/* ABOUTME: The part of the count that is about calls: which places two ways lead to, and what tests an argument.
 * ABOUTME: patch.pl puts it into Rhei.xs. */
typedef struct { const op_t *o; int sub; U32 n, looked; bool args, named, args_w, named_w; } cnt_pair;
static cnt_pair *cnt_pairs; static U32 cnt_npairs; 
#define CNT_PAIRS (1 << 18)
static int cnt_mode = -1;
#define CNT_PARAMS 32
static struct { bool done, tests, meth, code, calls; int nvars, *vars; U8 *entered; int npar; U8 par[CNT_PARAMS]; } cnt_info[CNT_SUBS];
/* the patterns of the calls of each sub, in the order in which they came. Of each kind: its hash, and how many calls had it */
enum { PAT_OVERLAP, PAT_TESTS, PAT_CALLEES, PAT_ALL, PAT_TYPES, PAT_TEXTS, PAT_N };
typedef struct { U32 n, cap; struct { U32 hash, calls; } *at; } cnt_kinds;
static cnt_kinds cnt_pat[CNT_SUBS][PAT_N];
static void cnt_one(int sub, int kind, U32 hash)
{ cnt_kinds *k = &cnt_pat[sub][kind]; U32 i; for (i = 0; i < k->n && k->at[i].hash != hash; i++) ;
  if (i == k->n) { if (k->n == k->cap) { k->cap = k->cap ? k->cap * 2 : 4; Renew(k->at, k->cap, __typeof__(*k->at)); } k->at[k->n].hash = hash; k->at[k->n++].calls = 0; } k->at[i].calls++; }
static int cnt_npar; /* parameters are numbered from 1, in the order in which the sub takes them */
static U8 cnt_next(void) { return cnt_npar < 250 ? ++cnt_npar : cnt_npar; }

static bool cnt_has_args(const rhei *r, const op_t *o)
{ const op_t *k; if (!o) return FALSE; if (o->var == r->args) return TRUE; for (k = o->first; k; k = k->sibling) if (cnt_has_args(r, k)) return TRUE; return FALSE; }
static void cnt_pads(const rhei *r, const op_t *o, U8 *is)
{ const op_t *k; if (!o) return; if (o->var >= 0 && r->vars[o->var].pad && r->vars[o->var].name[0] == '$' && !is[o->var]) is[o->var] = cnt_next(); for (k = o->first; k; k = k->sibling) cnt_pads(r, k, is); }
static const op_t *cnt_bare(const op_t *o)
{ while (o && o->type == OP_NULL && o->first && !o->first->sibling) o = o->first; return o; }
static void cnt_params(const rhei *r, const op_t *o, U8 *is)
{
    const op_t *k; U32 i;
    if (!o) return;
    if (o->sig) { for (i = 0; i < o->sig->n; i++) { const U8 at = cnt_next(); if (o->sig->vars[i] >= 0) is[o->sig->vars[i]] = at; }
        for (i = 0; i < o->sig->nnamed; i++) if (o->sig->named[i].var >= 0) is[o->sig->named[i].var] = cnt_next(); }
    if ((o->type == OP_ARGELEM || o->type == OP_ARGDEFELEM) && o->var >= 0 && !is[o->var]) is[o->var] = cnt_next();
    if ((o->type == OP_AASSIGN || o->type == OP_SASSIGN) && o->first && o->first->sibling && cnt_has_args(r, o->first))
        cnt_pads(r, o->first->sibling, is);
    for (k = o->first; k; k = k->sibling) cnt_params(r, k, is);
}
#define CNT_PAR(v, bit) (is[v] <= CNT_PARAMS ? (void)(cnt_info[at].par[is[v] - 1] |= (bit)) : (void)0)
static void cnt_tests(const rhei *r, const op_t *o, const U8 *is, int at)
{
    const op_t *k, *b;
    if (!o) return;
    b = cnt_bare(o->first);
    switch (o->type) {
    case OP_DEFINED: case OP_REF: case OP_ISA: case OP_BLESSED: case OP_REFTYPE: case OP_NOT:
    case OP_AND: case OP_OR: case OP_DOR: case OP_COND_EXPR: case OP_ANDASSIGN: case OP_ORASSIGN: case OP_DORASSIGN:
        if (b && b->var >= 0 && is[b->var]) { cnt_info[at].tests = TRUE; CNT_PAR(b->var, 1); } break;
    case OP_RV2CV: if (b && b->var >= 0 && is[b->var]) { cnt_info[at].code = TRUE; CNT_PAR(b->var, 2); } break;
    case OP_ENTERSUB: {
        const op_t *a = o->first, *last;
        cnt_info[at].calls = TRUE;
        if (a && a->type == OP_NULL && !a->sibling) a = a->first;
        if (a && a->type == OP_PUSHMARK) a = a->sibling;
        a = cnt_bare(a);
        for (last = a; last && last->sibling; last = last->sibling) ;
        if (last && (last->type == OP_METHOD || last->type == OP_METHOD_NAMED) && a && a->var >= 0 && is[a->var]) { cnt_info[at].meth = TRUE; CNT_PAR(a->var, 4); }
        if (last && cnt_bare(last)->var >= 0 && is[cnt_bare(last)->var] && last != a) { cnt_info[at].code = TRUE; CNT_PAR(cnt_bare(last)->var, 2); }
        if (o->asks_number && a && a->var >= 0 && is[a->var]) { cnt_info[at].tests = TRUE; CNT_PAR(a->var, 1); }
        break; }
    default: break;
    }
    for (k = o->first; k; k = k->sibling) cnt_tests(r, k, is, at);
}
static void cnt_globals(const rhei *r, const op_t *o, U8 *is)
{ const op_t *k; if (!o) return; if (o->var >= 0 && r->vars[o->var].gv && o->var != r->args) is[o->var] = 1; for (k = o->first; k; k = k->sibling) cnt_globals(r, k, is); }
static void cnt_look(rhei *r, sub_t *sub)
{
    const int at = sub->index; U8 *is; int i;
    if (cnt_info[at].done) return;
    cnt_info[at].done = TRUE;
    if (!sub->tree) return;
    Newxz(is, r->nvars + 1, U8); cnt_npar = 0; cnt_params(r, sub->tree, is); cnt_info[at].npar = cnt_npar; cnt_tests(r, sub->tree, is, at); Zero(is, r->nvars, U8);
    cnt_globals(r, sub->tree, is); for (i = 0; i < sub->nsees; i++) is[sub->sees[i]] = 2;
    Newx(cnt_info[at].vars, r->nvars + 1, int);
    for (i = 0; i < r->nvars; i++) if (is[i]) cnt_info[at].vars[cnt_info[at].nvars++] = i;
    Safefree(is); Newxz(cnt_info[at].entered, r->nsubs, U8); cnt_info[at].entered[at] = 1;
}
#define CNT_HOLES 64
static struct { cnt_pair *p; set_t args, named; state was; int nholes; set_t holes[CNT_HOLES]; U32 tests, callees, types, texts; } cnt_open[4096]; static int cnt_nopen;
static set_t cnt_places(pTHX_ rhei *r, set_t s)
{ pile all; U32 i; atom a; pile_start(&all); EACH (r, s, i, a) { const int k = r->atoms[a].kind; if (a != WORLD && a != ABSENT && (k == CELL || k == ARRAY || k == HASH || k == FIELDS)) pile_on(aTHX_ &all, &a, 1); } return pile_done(aTHX_ r, &all); }
static set_t cnt_common(pTHX_ rhei *r, set_t a, set_t b)
{ pile all; U32 i; atom x; pile_start(&all); EACH (r, a, i, x) if (has_atom(r, b, x)) pile_on(aTHX_ &all, &x, 1); return pile_done(aTHX_ r, &all); }
/* what the value may be, and all that it may lead to at once. The classes are those of the objects among that */
static value_t cnt_value(pTHX_ rhei *r, const state *s, set_t cells, value_t v)
{ U32 i; atom a; EACH (r, cells, i, a) { const leaf *l = a > MATCHED ? find(s->map, a) : NULL; if (a == ABSENT) v.type |= UNDEF; else if (!l) v.type |= ANY; else { v.type |= l->v.type; v.set = both(aTHX_ r, v.set, l->v.set); } } return v; }
static U32 cnt_classes(pTHX_ rhei *r, const state *s, set_t things, bool texts)
{ U32 i, h = 0; atom a; set_t all = 0; EACH (r, things, i, a) { const leaf *l; if (r->atoms[a].kind == TEXT) { if (texts) all = both(aTHX_ r, all, just(aTHX_ r, a)); continue; }
    if (r->atoms[a].kind == CODE) { h += mix(r->atoms[a].b, 77); continue; } l = find(s->map, a); if (l && l->classes) all = both(aTHX_ r, all, l->classes); } return mix(h, all); }
static U32 cnt_outcome(pTHX_ rhei *r, const state *s, value_t v)
{ U32 i, h; atom a; const type_t t = v.type; bool plain = FALSE, object = FALSE;
  EACH (r, v.set, i, a) if (r->atoms[a].kind != TEXT) { const leaf *l = find(s->map, a); if (l && l->classes) object = TRUE; if (!l || !l->classes || has_atom(r, l->classes, ABSENT)) plain = TRUE; }
  h = (t & UNDEFS ? 1 : 0) | (t & (FALSE_ | INT | STR | DUAL) ? 2 : 0) | (t & ~(UNDEFS | FALSE_ | LISTED | CLEAN) ? 4 : 0) | (t & TEXTS ? 8 : 0) | (t & REFS ? 16 : 0) | (t & WILD ? 32 : 0) | (plain ? 64 : 0) | (object ? 128 : 0); return h; }
static void cnt_before(pTHX_ rhei *r, state *s, atom code, const items *args, const op_t *o, sub_t *sub)
{ U32 tests = 0, callees = 0, types = 0, texts = 0; int nholes = 0;
    U32 h; cnt_pair *p; const UV work = r->work; list_t *l; U32 i; int v, k; set_t all = 0, twice = 0, named = 0; pin pn; items held;
    if (cnt_mode < 0) { cnt_mode = getenv("CNT_CALLS") != NULL; }
    cnt_look(r, sub);
    if (r->here && r->here->index < CNT_SUBS && cnt_info[r->here->index].entered) {
        U8 *to = cnt_info[r->here->index].entered; const U8 *from = cnt_info[sub->index].entered; if (from) for (k = 0; k < r->nsubs; k++) to[k] |= from[k]; }
    if (cnt_nopen >= 4096) return;
    cnt_open[cnt_nopen].p = NULL; cnt_nopen++;
    if (!cnt_pairs) Newxz(cnt_pairs, CNT_PAIRS, cnt_pair);
    for (h = (U32)((PTR2UV(o) >> 4) * 31 + sub->index * 7919) & (CNT_PAIRS - 1); cnt_pairs[h].o && (cnt_pairs[h].o != o || cnt_pairs[h].sub != sub->index); h = (h + 1) & (CNT_PAIRS - 1)) ;
    p = &cnt_pairs[h]; if (!p->o) { p->o = o; p->sub = sub->index; cnt_npairs++; }
    p->n++;
    if (!cnt_mode || !args || s->dead || r->gave_up || (p->n & (p->n - 1)) || p->looked >= 8) return;
    p->looked++;
    l = list_of(aTHX_ r, *args); held = a_list(aTHX_ r, l); HOLD(r, pn, &held, 1);
    for (i = 0; i < held.first->list->n + 2; i++) {
        const entry *e; set_t one; l = held.first->list; e = i < l->n ? &l->at[i] : &l->rest[i - l->n];
        if (!e->cells && !e->v.set) continue;
        one = cnt_places(aTHX_ r, reached(aTHX_ r, s, both(aTHX_ r, e->cells, e->v.set)));
        twice = both(aTHX_ r, twice, cnt_common(aTHX_ r, one, all)); all = both(aTHX_ r, all, one);
        if (nholes < CNT_HOLES) cnt_open[cnt_nopen - 1].holes[nholes++] = one;
        { const value_t v = cnt_value(aTHX_ r, s, e->cells, e->v); const U8 how = i < (U32)cnt_info[sub->index].npar && i < CNT_PARAMS ? cnt_info[sub->index].par[i] : 0;
          if (how & 1) tests = mix(tests, i * 256 + cnt_outcome(aTHX_ r, s, v));
          if (how & 6) callees = mix(mix(callees, i * 2 + (v.type & WILD ? 1 : 0)), cnt_classes(aTHX_ r, s, v.set, TRUE));
          types = mix(mix(types, (UV)i << 32 | (v.type & ~(CLEAN | LISTED))), cnt_classes(aTHX_ r, s, v.set, FALSE)); texts = mix(texts, cnt_classes(aTHX_ r, s, v.set, TRUE)); }
    }
    LET_GO(r, pn);
    for (k = 0; k < r->nsubs; k++) if (cnt_info[sub->index].entered[k] && cnt_info[k].done)
        for (v = 0; v < cnt_info[k].nvars; v++) { const int var = cnt_info[k].vars[v]; set_t to = name_now(r, s, r->vars[var].key);
            if (k == sub->index) to = both(aTHX_ r, to, name_now(r, s, atom_by(aTHX_ r, BY_PART, NAME, code, var)));
            if (to && nholes < CNT_HOLES) cnt_open[cnt_nopen - 1].holes[nholes++] = cnt_places(aTHX_ r, reached(aTHX_ r, s, to));
            if (to && k == sub->index && r->vars[var].name[0] == '$') { const value_t v = cnt_value(aTHX_ r, s, to, NOTHING_YET); types = mix(mix(types, (UV)var << 32 | (v.type & ~(CLEAN | LISTED))), cnt_classes(aTHX_ r, s, v.set, FALSE)); texts = mix(texts, cnt_classes(aTHX_ r, s, v.set, TRUE)); }
            named = both(aTHX_ r, named, to); }
    named = cnt_common(aTHX_ r, cnt_places(aTHX_ r, reached(aTHX_ r, s, named)), all);
    if (twice) p->args = TRUE; if (named) p->named = TRUE;
    cnt_open[cnt_nopen - 1].p = p; cnt_open[cnt_nopen - 1].args = twice; cnt_open[cnt_nopen - 1].named = named; cnt_open[cnt_nopen - 1].was = *s;
    cnt_open[cnt_nopen - 1].nholes = nholes; cnt_open[cnt_nopen - 1].tests = tests; cnt_open[cnt_nopen - 1].callees = callees; cnt_open[cnt_nopen - 1].types = types; cnt_open[cnt_nopen - 1].texts = texts;
    r->work = work; cnt_w = work;
}
static bool cnt_written(pTHX_ rhei *r, const state *was, const state *s, const sub_t *sub, set_t set)
{ U32 i; atom a; const run *of;
  EACH (r, set, i, a) {
    if (sub->shared) { for (of = sub->shared; of; of = of->up) if (a < of->cap_is_written && of->is_written[a]) return TRUE; }
    else { const leaf *x = find(was->map, a), *y = s->dead ? x : find(s->map, a); if (x != y && (!x || !y || !same_leaf(x, y))) return TRUE; } }
  return FALSE; }
/* Which holes lead to the same written thing: a bit for each hole, and all such sets of bits together */
static U32 cnt_overlap(pTHX_ rhei *r, const state *s, const sub_t *sub, int at)
{ UV *holes; U32 i, n = 0, h = 0, k; atom a; int j; set_t all = 0; UV seen[256];
  for (j = 0; j < cnt_open[at].nholes; j++) all = both(aTHX_ r, all, cnt_open[at].holes[j]);
  Newxz(holes, r->natoms + 1, UV);
  for (j = 0; j < cnt_open[at].nholes; j++) EACH (r, cnt_open[at].holes[j], i, a) holes[a] |= (UV)1 << j;
  EACH (r, all, i, a) if (holes[a] & (holes[a] - 1)) { for (k = 0; k < n && seen[k] != holes[a]; k++) ; if (k < n || n == 256 || !cnt_written(aTHX_ r, &cnt_open[at].was, s, sub, just(aTHX_ r, a))) continue; seen[n++] = holes[a]; h += mix(holes[a], 5); }
  Safefree(holes); return h; }
static bool cnt_is_leaf(rhei *r, sub_t *sub) { cnt_look(r, sub); return !cnt_info[sub->index].calls && sub->tree && !sub->is_main; }
static cnt_kinds cnt_dp[CNT_SUBS][2];
static void cnt_add(cnt_kinds *k, U32 hash)
{ U32 i; for (i = 0; i < k->n && k->at[i].hash != hash; i++) ;
  if (i == k->n) { if (k->n == k->cap) { k->cap = k->cap ? k->cap * 2 : 4; Renew(k->at, k->cap, __typeof__(*k->at)); } k->at[k->n].hash = hash; k->at[k->n++].calls = 0; } k->at[i].calls++; }
static U32 cnt_num(const rhei *r, U32 *num, atom *queue, U32 *n, atom a)
{ if (a <= MATCHED) return a; if (r->atoms[a].kind == CODE) return 1000000 + r->atoms[a].b; if (a >= cnt_nstamp || cnt_stamp[a] != cnt_serial) return 999999; if (!num[a]) { queue[(*n)++] = a; num[a] = *n; } return num[a] + 10; }
static void cnt_deep(pTHX_ rhei *r, const state *s, const sub_t *sub)
{ U32 *num, n = 0, at, i, h = 1, ht = 1; atom *queue, a; int v; const int id = sub->index;
  Newxz(num, r->natoms + 1, U32); Newx(queue, r->natoms + 1, atom);
  cnt_num(r, num, queue, &n, r->vars[r->args].key);
  for (v = 0; v < cnt_info[id].nvars; v++) cnt_num(r, num, queue, &n, r->vars[cnt_info[id].vars[v]].key);
  for (at = 0; at < n; at++) { const leaf *l = find(s->map, a = queue[at]); atom x;
    h = mix(h, at * 32 + r->atoms[a].kind * 2 + r->atoms[a].many); if (!l) continue;
    h = mix(h, l->v.type & ~(CLEAN | LISTED)); h = mix(h, l->classes);
    EACH (r, l->v.set, i, x) if (r->atoms[x].kind == TEXT) ht = mix(ht, (UV)at << 32 | x); else h = mix(h, cnt_num(r, num, queue, &n, x));
    if (l->shape) { U32 k; for (k = 0; k <= l->shape->n; k++) { const set_t c = k < l->shape->n ? l->shape->at[k].cells : l->shape->rest; bool any = FALSE; EACH (r, c, i, x) if (x > MATCHED && x < cnt_nstamp && cnt_stamp[x] == cnt_serial) any = TRUE;
        if (!any) continue; h = mix(h, k < l->shape->n ? l->shape->at[k].part : 7); EACH (r, c, i, x) h = mix(h, cnt_num(r, num, queue, &n, x)); } } }
  Safefree(num); Safefree(queue); cnt_add(&cnt_dp[id][0], h); cnt_add(&cnt_dp[id][1], mix(h, ht)); }
static void cnt_after(pTHX_ rhei *r, state *s, const op_t *o, sub_t *sub)
{ cnt_pair *p; int at; PERL_UNUSED_ARG(o); if (!cnt_nopen) return; at = --cnt_nopen; p = cnt_open[at].p; if (!p) return;
  if (cnt_written(aTHX_ r, &cnt_open[at].was, s, sub, cnt_open[at].args)) p->args_w = TRUE;
  if (cnt_written(aTHX_ r, &cnt_open[at].was, s, sub, cnt_open[at].named)) p->named_w = TRUE;
  { const U32 h = cnt_overlap(aTHX_ r, s, sub, at), all = mix(mix(h, cnt_open[at].tests), cnt_open[at].callees); const int i = sub->index;
    cnt_one(i, PAT_OVERLAP, h); cnt_one(i, PAT_TESTS, cnt_open[at].tests); cnt_one(i, PAT_CALLEES, cnt_open[at].callees); cnt_one(i, PAT_ALL, all); cnt_one(i, PAT_TYPES, mix(all, cnt_open[at].types)); cnt_one(i, PAT_TEXTS, mix(mix(all, cnt_open[at].types), cnt_open[at].texts)); } }

static void
follow(pTHX_ rhei *r)
{
    int i; U32 h; double sum_max = 0, sum_maxw = 0; const char *why;
    cnt_work = &r->work; cnt_t0 = cnt_t = cnt_clock(); cnt_w = (double)r->work;
    follow_x(aTHX_ r);
    cnt_tick();
    why = r->gave_up ? SvPV_nolen(r->gave_up) : r->wanted && av_count(r->wanted) ? "MORE FILES" : "done";
    fprintf(stderr, "CNT end\t%.2f\t%s\n", cnt_clock() - cnt_t0, why);
    for (i = 0; i < C_N; i++) fprintf(stderr, "CNT cat\t%s\t%.3f\t%.4f\t%.1f\n", cnt_name[i], cnt[i].t, cnt[i].w / ((UV)1 << 30), cnt[i].b / 1048576);
    { sub_t *sub; for (sub = r->subs; sub; sub = sub->next) { i = sub->index; cnt_look(r, sub); if (!cnt_sub[i].first) continue; sum_max += cnt_sub[i].max_t; sum_maxw += cnt_sub[i].max_w;
        fprintf(stderr, "CNT sub\t%s\t%u\t%u\t%u\t%u\t%u\t%.3f\t%.3f\t%d%d%d%d\t%d\n", SvPV_nolen(sub->full ? sub->full : sub->name), cnt_sub[i].calls, cnt_sub[i].first, cnt_sub[i].settle, cnt_sub[i].follow, cnt_sub[i].shared, cnt_sub[i].t, cnt_sub[i].max_t, cnt_info[i].tests, cnt_info[i].meth, cnt_info[i].code, cnt_info[i].calls, sub->is_main); } }
    fprintf(stderr, "CNT max\t%.3f\t%.4f\n", sum_max, sum_maxw / ((UV)1 << 30));
    for (h = 0; cnt_pairs && h < CNT_PAIRS; h++) if (cnt_pairs[h].o) { const cnt_pair *p = &cnt_pairs[h];
        fprintf(stderr, "CNT pair\t%d\t%u\t%u\t%d%d%d%d\t%d%d%d\n", p->sub, p->n, p->looked, p->args, p->named, p->args_w, p->named_w, cnt_info[p->sub].tests, cnt_info[p->sub].meth, cnt_info[p->sub].code); }
    for (i = 0; i < r->nsubs; i++) if (cnt_pat[i][PAT_ALL].n) { int k; U32 j; fprintf(stderr, "CNT pattern\t%d\t%d", i, cnt_info[i].calls);
        for (k = 0; k < PAT_N; k++) { fprintf(stderr, "\t"); for (j = 0; j < cnt_pat[i][k].n; j++) fprintf(stderr, "%s%u", j ? "," : "", cnt_pat[i][k].at[j].calls); } fprintf(stderr, "\t%s\n", SvPV_nolen(r->sub_at[i]->full ? r->sub_at[i]->full : r->sub_at[i]->name)); }
    for (i = 0; i < r->nsubs; i++) if (cnt_dp[i][0].n) { int k; U32 j; fprintf(stderr, "CNT deep\t%d\t0", i);
        for (k = 0; k < 2; k++) { fprintf(stderr, "\t"); for (j = 0; j < cnt_dp[i][k].n; j++) fprintf(stderr, "%s%u", j ? "," : "", cnt_dp[i][k].at[j].calls); } fprintf(stderr, "\t%s\n", SvPV_nolen(r->sub_at[i]->full ? r->sub_at[i]->full : r->sub_at[i]->name)); }
}
