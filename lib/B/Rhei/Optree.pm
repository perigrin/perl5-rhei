# ABOUTME: Copies the ops of one sub into plain data, as perl's optimiser changes and frees the ops themselves.
# ABOUTME: Runs inside the hook, while perl compiles the program.
package B::Rhei::Optree;
use v5.44;
use B qw(OPf_KIDS SVf_FAKE);

# A sub is { kind, name, file, line, root, tree, cv }, or has "failed" in place of a tree and a file. "cv" keeps the sub alive,
# so that no other sub or variable gets an address that is in use here as a name.
#
# An op is { name, flags, private, line, kids }, and where there is one:
#   was     what the op was before perl made it null
#   var     the variable it works on, as NAME:ADDRESS, the same in each sub that can see it
#   global  the full name of a package variable or a sub
#   const   the value of a constant
#   label   of a statement, or of the loop that last, next and redo go to
#   code    the root of the sub that sub {...} makes
sub copy ( $cv, $kind ) {
    my $sub = { kind => $kind, name => $kind, cv => $cv };
    return $sub if $kind eq 'eval';    # B has no way to the ops of a file or a string that is being compiled
    eval {
        my $b    = B::svref_2object($cv);
        my $root = $kind eq 'main' ? B::main_root() : $b->ROOT;
        my $gv   = $b->GV;
        $sub->{name} = $gv->NAME if $kind eq 'sub' && $gv->can('NAME');
        $sub->{root} = $$root;
        my ( $names, $values ) = $b->PADLIST->ARRAY;
        my $pad = { cv => $b, names => [ $names->ARRAY ], values => [ $values->ARRAY ], at => {} };
        $sub->{tree} = copy_op( $root, $pad );
        $sub->@{qw(file line)} = $pad->{at}->@{qw(file first)};
        1;
    } or $sub->{failed} = $@ =~ s/\n.*//sr;
    return $sub;
}

sub copy_op ( $op, $pad ) {
    my $at   = $pad->{at};
    my $copy = { name => $op->name, flags => $op->flags, private => $op->private, kids => [] };
    $copy->{was} = B::ppname( $op->targ ) =~ s/^pp_//r if $copy->{name} eq 'null';

    my $class = B::class($op);
    if ( $class eq 'COP' ) {
        $at->{line} = $op->line;
        $at->{first} //= $op->line;
        $at->{file}  //= $op->file;
        $copy->{label} = $op->label if defined $op->label;
    }
    elsif ( $class eq 'PVOP' ) { $copy->{label} = $op->pv }
    elsif ( $class eq 'SVOP' || $class eq 'PADOP' ) {
        my $sv = $class eq 'PADOP' ? $pad->{values}[ $op->padix ] : $op->sv;
        $sv = $pad->{values}[ $op->targ ] if !$$sv;    # with threads a constant may be in the pad
        if    ( $copy->{name} eq 'const' )                  { $copy->{const}  = $sv->object_2svref->$* }
        elsif ( B::class($sv) eq 'GV' )                     { $copy->{global} = $sv->STASH->NAME . '::' . $sv->SAFENAME }
        elsif ( B::class($sv) eq 'CV' && ${ $sv->ROOT } )   { $copy->{code}   = ${ $sv->ROOT } }
    }
    $copy->{line} = $at->{line} // 0;
    $copy->{var}  = $_ for grep { defined } variable( $op, $pad );

    if ( $op->flags & OPf_KIDS ) {
        for ( my $kid = $op->first ; $$kid ; $kid = $kid->sibling ) {
            push $copy->{kids}->@*, copy_op( $kid, $pad );
        }
    }
    return $copy;
}

# The variable whose slot the op has as its target. In a few ops the target is a number of another kind.
sub variable ( $op, $pad ) {
    return undef if !$op->targ || $op->name =~ /^(?:null|const|nextstate|dbstate|leave\w*)$/;
    my $name = $pad->{names}[ $op->targ ];
    return undef if !$name || !$name->can('PV') || !length( $name->PV // '' );

    # A sub that uses a variable of an outer sub has a name of its own for it, which says where the outer one is.
    my $cv = $pad->{cv};
    while ( $name->FLAGS & SVf_FAKE ) {
        $cv = $cv->OUTSIDE;
        $name = ( $cv->PADLIST->ARRAYelt(0)->ARRAY )[ $name->PARENT_PAD_INDEX ];
    }
    return $name->PV . ":$$name";
}

1;
