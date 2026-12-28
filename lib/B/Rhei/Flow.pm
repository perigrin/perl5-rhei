# ABOUTME: Finds the types in a program by running its ops over types in place of values, until nothing changes.
# ABOUTME: An op without a rule stops the analysis, as it may write, jump, make an alias or run hidden code.
use v5.44;
use experimental 'class';

# What is known at one point of a sub. "vars" has a type for each variable that has been written or tested on
# the way here. "undo" is what must be done on the way out of the scopes that are open: { var, type } gives
# a local its old value back, and { defer } is a block to run.
class B::Rhei::State {
    field $vars :param :reader = {};
    field $undo :param :reader = [];
    field $dead :param :reader = 0;    # no run comes here

    method copy () { return __CLASS__->new( vars => {%$vars}, undo => [ map { {%$_} } @$undo ], dead => $dead ) }
    method kill () { $dead = 1; return }

    # Turns this state into that of a point where this way and $that one meet. What only one way has written
    # had $before->(VARIABLE) on the other.
    method meet ( $that, $before ) {
        return if $that->dead;
        if ($dead) {
            ( $vars, $undo, $dead ) = ( { $that->vars->%* }, [ map { {%$_} } $that->undo->@* ], 0 );
            return;
        }
        die "a local that only one way comes to\n" if @$undo != $that->undo->@*;
        for my $var ( keys { %$vars, $that->vars->%* }->%* ) {
            my ( $mine, $its ) = map { $_ // $before->($var) } $vars->{$var}, $that->vars->{$var};
            $vars->{$var} = $mine->join($its) if $mine->show ne $its->show;
        }
        for my $i ( 0 .. $#$undo ) {
            my $its = $that->undo->[$i];
            $undo->[$i]{type} = $undo->[$i]{type}->join( $its->{type} ) if $its->{type};
        }
        return;
    }

    method print () {
        return 'dead' if $dead;
        return join ';', ( map { "$_=" . $vars->{$_}->show } sort keys %$vars ), map { $_->{type} ? $_->{type}->show : 'defer' } @$undo;
    }
}

# An op gives a list of items. An item is
#   a type                      one value that is worked out
#   a string                    a variable, which is read when the operator runs and not before
#   { scalar, list, seen }      a type where one value is wanted, and a list where any number may be. "seen" has the
#                               variables it may stand for, with the types they had: a later write to one joins it.
class B::Rhei::Flow {
    use B ();
    use B::Rhei::Type;
    use B::Rhei::List;

    field $subs  :param;           # what B::Rhei::Optree copied
    field $names :param = [];      # the functions whose calls are asked about
    field $gave_up :reader;        # why there are no types, or undef
    field $file    :reader;

    field %sub;                    # root => sub: the subs in the file of the program
    field %owner;                  # variable => root of the sub that has its `my`
    field %users;                  # variable => { root of a sub that names it => 1 }
    field %named;                  # variable => 1: a sub with a name uses it from outside
    field %writes;                 # variable => { root => all types that sub writes to it }
    field %gives;                  # root => { scalar, list }: what the sub gives
    field %calls;                  # root => { root => 1 }
    field %probed;                 # line => { op => arguments }
    field $changed;

    field $here;                   # the root of the sub that is read now
    field $line = 0;
    field @frames;                 # the loops, evals and the sub that are open, the innermost last

    my sub type (@names) { return B::Rhei::Type->of(@names) }
    my sub list (@types) { return B::Rhei::List->of(@types) }

    # Ops that cannot die by themselves. Any other may, which matters in an eval.
    my %SAFE = map { $_ => 1 } qw(
        null pushmark nextstate scope leave lineseq const undef padsv rv2sv gvsv gv sassign emptyavhv
        anoncode and or cond_expr enter leaveloop leavetry return last next redo pushdefer
    );
    my %ALSO = ( null => { map { $_ => 1 } qw(null list scope lineseq nextstate pushmark const not rv2cv) } );

    # Each op with a rule has a method here. An op that is not in this table stops the analysis.
    my %RULE;

    method give_up ($why) { die "line $line: $why\n" }

    method run () {
        eval { $self->prepare; $self->settle; 1 } or do {
            my $why = $@;
            die $why if $why =~ / at \S+ line \d+\.$/;    # a bug here, and nothing about the program
            $gave_up = $why =~ s/\n\z//r =~ s/^(?!line )/line $line: /r;
        };
        return $self;
    }

    # Which subs are the program, and who names which variable.
    method prepare () {
        my ($main) = grep { $_->{kind} eq 'main' } @$subs;
        $file = $main->{file} // $0;
        for my $sub ( grep { $_->{kind} ne 'eval' } @$subs ) {
            next if ( $sub->{file} // $file ) ne $file;
            $line = $sub->{line} // 0;
            $self->give_up("cannot read the sub $sub->{name}: $sub->{failed}") if $sub->{failed};
            if ( $sub->{name} eq 'BEGIN' ) {
                $self->only_a_use( $sub->{tree} );
                next;
            }
            $sub{ $sub->{root} } = $sub;
        }
        for my $root ( keys %sub ) {
            my @ops = $sub{$root}{tree};
            while ( my $op = shift @ops ) {
                push @ops, $op->{kids}->@*;
                my $var = $op->{var} // ( $op->{global} && "\$$op->{global}" ) // next;
                $users{$var}{$root} = 1;
                $owner{$var} = $root if $op->{var} && $op->{private} & B::OPpLVAL_INTRO;
            }
        }
        for my $var ( keys %owner ) {
            $named{$var} = 1 if grep { $_ ne $owner{$var} && $sub{$_}{name} ne '__ANON__' } keys $users{$var}->%*;
        }
        return;
    }

    # A `use` line has run by now, and is a BEGIN block of a known shape. Any other block may have done anything.
    method only_a_use ($op) {
        state %MAY_HAVE = map { $_ => 1 } qw(leavesub lineseq nextstate require const entersub pushmark method_named null stub);
        $line ||= $op->{line};
        $self->give_up('a BEGIN block') if !$MAY_HAVE{ $op->{name} };
        $self->only_a_use($_) for $op->{kids}->@*;
        return;
    }

    # Goes over all subs until no sub writes, gives or calls more than it did the time before.
    method settle () {
        do {
            $changed = 0;
            $self->read_sub($_) for sort keys %sub;
        } while $changed;
        return;
    }

    method read_sub ($root) {
        ( $here, @frames ) = $root;
        my $state = B::Rhei::State->new;
        my $frame = $self->open_frame( 'sub', $state );
        my @items = $self->op( $sub{$root}{tree}, $state );
        $self->leave_with( $frame, $state, @items ) if !$state->dead;
        pop @frames;
        for my $given ( $frame->{gives}->@* ) {
            my $had = $gives{$root};
            my $has = $had ? { map { $_ => $had->{$_}->join( $given->{$_} ) } qw(scalar list) } : $given;
            $changed = 1 if !$had || grep { $had->{$_}->show ne $has->{$_}->show } qw(scalar list);
            $gives{$root} = $has;
        }
        return;
    }

    # ---- variables

    # All that a variable may ever hold.
    method whole ($var) {
        my @first;
        if    ( $var =~ /^\$[\w:]+::\w+$/ && !$owner{$var} )       { push @first, $self->first_value($var) }
        elsif ( $named{$var} || keys( ( $users{$var} // {} )->%* ) < 2 ) { push @first, type('Undef') }
        return type()->join( @first, values( ( $writes{$var} // {} )->%* ) );
    }

    # What a package variable holds now, before the program runs.
    method first_value ($var) {
        no strict 'refs';
        my $ref = \${ substr $var, 1 };
        $self->give_up("$var has a value that a module gave it") if tied $$ref || ref $$ref;
        return B::Rhei::Type->of_literal($$ref);
    }

    method is_perls ($var) { return $var =~ /^\$main::(?:\W|\^|[\0-\x1f]|\d+$)/ }

    method read ( $var, $state ) {
        return type('Scalar') if $self->is_perls($var);
        return $state->vars->{$var} // $self->whole($var);
    }

    method write ( $var, $type, $state ) {
        $self->give_up("a write to $var") if $self->is_perls($var);
        $self->give_up("a write to the variable of a foreach") if grep { ( $_->{var} // '' ) eq $var } @frames;
        $state->vars->{$var} = $type;
        $self->note_write( $var, $type );
        return;
    }

    method note_write ( $var, $type ) {
        my $had = $writes{$var}{$here};
        my $has = $had ? $had->join($type) : $type;
        $changed = 1 if !$had || $had->show ne $has->show;
        $writes{$var}{$here} = $has;
        return;
    }

    # What the subs @roots, and all that they may call, write to a variable.
    method written_by ( $var, @roots ) {
        my ( %seen, @types );
        while ( defined( my $root = shift @roots ) ) {
            next if $seen{$root}++;
            push @roots, keys( ( $calls{$root} // {} )->%* );
            push @types, $writes{$var}{$root} // () if $root ne ( $owner{$var} // '' ) || $here ne $root;
        }
        return @types;
    }

    # ---- items

    method scalar_of ( $state, @items ) {
        my $item = $items[-1] // return type('Undef');
        return $self->read( $item, $state ) if !ref $item;
        return $item                        if ref $item ne 'HASH';
        return $item->{scalar}->join( $self->written_since( $item, $state ) );
    }

    method list_of ( $state, @items ) {
        my $all = list();
        for my $item (@items) {
            if ( ref $item eq 'HASH' ) {
                my $list = $item->{list};
                if ( my @more = $self->written_since( $item, $state ) ) {
                    $list = $list->join( B::Rhei::List->new( at => [ type()->join(@more) ], always => 0 ) );
                }
                $all = $all->append($list);
            }
            else { $all = $all->append( list( $self->scalar_of( $state, $item ) ) ) }
        }
        return $all;
    }

    method written_since ( $item, $state ) {
        my $seen = $item->{seen} // {};
        return map { $self->read( $_, $state ) } grep { ( $state->vars->{$_} // 0 ) != ( $seen->{$_} // 0 ) } keys %$seen;
    }

    # One item for what several ways give, each { state, items }, once they have met in $state.
    method choice ( $state, @ways ) {
        my ( $scalar, $list, %seen );
        for my $way (@ways) {
            next if $way->{state}->dead;
            my @items = $way->{items}->@*;
            my $one   = $self->scalar_of( $way->{state}, @items );
            my $many  = $self->list_of( $way->{state}, @items );
            $scalar = $scalar ? $scalar->join($one) : $one;
            $list   = $list   ? $list->join($many)  : $many;
            $seen{$_} = $state->vars->{$_} for map { ref $_ eq 'HASH' ? keys( ( $_->{seen} // {} )->%* ) : ref $_ ? () : $_ } @items;
        }
        return $scalar ? { scalar => $scalar, list => $list, seen => \%seen } : type();
    }

    # ---- the way in and out of blocks

    method open_frame ( $kind, $state, %more ) {
        push @frames, { kind => $kind, depth => scalar $state->undo->@*, map( { $_ => [] } qw(last next redo dies gives) ), %more };
        return $frames[-1];
    }

    # Undoes what was opened since the depth $to, the newest first.
    method unwind ( $state, $to ) {
        while ( !$state->dead && $state->undo->@* > $to ) {
            my $undo = pop $state->undo->@*;
            if ( $undo->{defer} ) { $self->op( $undo->{defer}, $state ) }
            else {
                my @others = $self->is_shared( $undo->{var} ) ? values( ( $writes{ $undo->{var} } // {} )->%* ) : ();
                $state->vars->{ $undo->{var} } = $undo->{type}->join(@others);
            }
        }
        return;
    }

    method is_shared ($var) { return !$owner{$var} || keys( $users{$var}->%* ) > 1 }

    # The state in which a way out arrives at its frame. The frames inside that one are closed meanwhile.
    method arrive ( $frame, $state ) {
        my $copy = $state->copy;
        my @open = @frames;
        pop @frames while @frames && $frames[-1] != $frame;
        $self->unwind( $copy, $frame->{depth} );
        @frames = @open;
        return $copy;
    }

    # A return, or the end of a sub or an eval: the values are read before the scope is left.
    method leave_with ( $frame, $state, @items ) {
        my %given = ( scalar => $self->scalar_of( $state, @items ), list => $self->list_of( $state, @items ) );
        push $frame->{gives}->@*, { %given, state => $self->arrive( $frame, $state ) };
        return;
    }

    method may_die ($state) {
        return if $state->dead;
        my ($eval) = grep { $_->{kind} eq 'eval' } reverse @frames;
        push $eval->{dies}->@*, $self->arrive( $eval, $state ) if $eval;
        return;
    }

    method meet ( $into, @states ) {
        $into->meet( $_, sub ($var) { $self->whole($var)->join( type('Undef') ) } ) for @states;
        return $into;
    }

    # ---- the ops

    method op ( $op, $state ) {
        return () if $state->dead;    # nothing comes here, so it gives nothing and may even have no rule
        $line = $op->{line} if $op->{line};
        my $name = $op->{name};
        my $rule = $RULE{$name};
        $self->give_up("no rule for $name") if !$rule;
        $self->give_up("no rule for a $op->{was} that perl has changed") if $name eq 'null' && !$ALSO{null}{ $op->{was} };
        return $self->$rule( $op, $state ) if $SAFE{$name};
        $self->may_die($state);
        my @items = $self->$rule( $op, $state );
        $self->may_die($state);
        return @items;
    }

    # Each kid in turn: a list of values.
    method all_kids ( $op, $state ) { return map { $self->op( $_, $state ) } $op->{kids}->@* }

    # Statements: the last one gives the value.
    method statements ( $state, @ops ) {
        my @items;
        for my $op (@ops) {
            next if $op->{name} =~ /^(?:nextstate|enter|entertry|unstack)$/ || ( $op->{was} // '' ) eq 'nextstate';
            @items = $self->op( $op, $state );
        }
        return @items;
    }

    # A block that is a scope of its own. What it gives is read before its variables are gone.
    method block ( $op, $state ) {
        my $depth = $state->undo->@*;
        my @items = $self->statements( $state, $op->{kids}->@* );
        if ( $state->undo->@* > $depth && !$state->dead ) {
            @items = { scalar => $self->scalar_of( $state, @items ), list => $self->list_of( $state, @items ) };
            $self->unwind( $state, $depth );
        }
        return @items;
    }

    method nothing ( $op, $state ) { return () }

    method null ( $op, $state ) {
        return () if $op->{was} =~ /^(?:const|pushmark|nextstate|rv2cv)$/;
        return $self->statements( $state, $op->{kids}->@* ) if $op->{was} =~ /^(?:scope|lineseq)$/;
        return $self->all_kids( $op, $state );
    }

    method constant ( $op, $state ) {
        $self->give_up('a constant that is a reference') if ref $op->{const};
        return B::Rhei::Type->of_literal( $op->{const} );
    }

    method undefined ( $op, $state ) {
        $self->give_up('undef of a variable') if $op->{kids}->@*;
        return type('Undef');
    }

    method variable ( $op, $state ) {
        my $var = $op->{var} // do {
            my ($gv) = $op->{name} eq 'gvsv' ? $op : $op->{kids}->@*;
            $self->give_up('a symbolic reference, or one that is followed') if !$gv->{global};
            "\$$gv->{global}";
        };
        return $var if !( $op->{private} & B::OPpLVAL_INTRO );
        if ( $op->{var} ) {
            $self->give_up('a state variable') if $op->{private} & B::OPpPAD_STATE;
            my @others = $named{$var} ? map { $writes{$var}{$_} } grep { $_ ne $here } keys( ( $writes{$var} // {} )->%* ) : ();
            $self->write( $var, type('Undef')->join(@others), $state ) if !$op->{is_target};
        }
        else {
            $self->give_up("local $var") if $self->is_perls($var);
            push $state->undo->@*, { var => $var, type => $self->read( $var, $state ) };
            $self->write( $var, type('Undef'), $state ) if !$op->{is_target};
        }
        return $var;
    }

    # Writes to what is on the left of an `=`.
    method assign_to ( $op, $type, $state ) {
        return if $op->{name} eq 'undef' && !$op->{kids}->@*;
        $self->give_up("no rule for an assignment to $op->{name}") if $op->{name} !~ /^(?:padsv|rv2sv|gvsv)$/;
        my $var = $self->variable( { %$op, is_target => 1 }, $state );
        $self->write( $var, $type, $state );
        return $var;
    }

    method assign ( $op, $state ) {
        my ( $value, $target ) = $op->{kids}->@*;
        $self->give_up('no rule for this kind of assignment') if !$target || $op->{private} & B::OPpASSIGN_BACKWARDS;
        my @items = $self->op( $value, $state );
        return () if $state->dead;
        return $self->assign_to( $target, $self->scalar_of( $state, @items ), $state );
    }

    # perl gives some ops the variable to write to, in place of an assignment around them.
    method into_target ( $op, $type, $state ) {
        return $type if !( $op->{private} & B::OPpTARGET_MY );
        $self->give_up('a state variable') if $op->{private} & B::OPpPAD_STATE && $op->{name} eq 'emptyavhv';
        $self->write( $op->{var}, $type, $state );
        return $op->{var};
    }

    method empty ( $op, $state ) {
        return $self->into_target( $op, type( $op->{private} & B::OPpEMPTYAVHV_IS_HV ? 'HashRef' : 'ArrayRef' ), $state );
    }

    method container ( $op, $state ) {
        my @items = $self->all_kids( $op, $state );
        return $state->dead ? () : type( $op->{name} eq 'anonhash' ? 'HashRef' : 'ArrayRef' );
    }

    method code ( $op, $state ) { return type('CodeRef') }

    # @ARGV is the only array with a rule: strings, any number of them.
    method array ( $op, $state ) {
        my ($gv) = $op->{kids}->@*;
        $self->give_up('no rule for an array but @ARGV') if ( $gv->{global} // '' ) ne 'main::ARGV';
        return { scalar => type('Int'), list => B::Rhei::List->new( at => [], always => 0, rest => type('Str') ) };
    }

    # ---- branches

    # Reads a test, and gives the state on each way out of it: where it holds, and where it fails.
    method test ( $op, $state ) {
        my @items = $self->op( $op, $state );
        my ( $yes, $no ) = ( $state->copy, $state->copy );
        return ( $yes, $no, \@items, \@items ) if $state->dead;
        my $type = $self->scalar_of( $state, @items );
        my ( @if_yes, @if_no );
        for ( [ $yes, $type->if_true, \@if_yes ], [ $no, $type->if_false, \@if_no ] ) {
            my ( $way, $left, $gives ) = @$_;
            if ( $left->is_none ) { $way->kill }
            elsif ( @items && !ref $items[-1] && !$self->is_perls( $items[-1] ) ) {
                $way->vars->{ $items[-1] } = $left;
                @$gives = $items[-1];
            }
            else { @$gives = $left }
        }
        return ( $yes, $no, \@if_yes, \@if_no );
    }

    method logic ( $op, $state ) {
        my ( $test, $then ) = $op->{kids}->@*;
        my ( $yes, $no, $if_yes, $if_no ) = $self->test( $test, $state );
        ( $yes, $no, $if_yes, $if_no ) = ( $no, $yes, $if_no, $if_yes ) if $op->{name} eq 'or';
        my @items = $self->op( $then, $yes );
        return $self->ways_meet( $state, { state => $yes, items => \@items }, { state => $no, items => $if_no } );
    }

    method cond ( $op, $state ) {
        my ( $test, $then, $else ) = $op->{kids}->@*;
        my ( $yes, $no ) = $self->test( $test, $state );
        my @then = $self->op( $then, $yes );
        my @else = $self->op( $else, $no );
        return $self->ways_meet( $state, { state => $yes, items => \@then }, { state => $no, items => \@else } );
    }

    method ways_meet ( $state, @ways ) {
        $state->kill;
        $self->meet( $state, map { $_->{state} } @ways );
        return $state->dead ? () : $self->choice( $state, @ways );
    }

    # ---- calls

    method call ( $op, $state ) {
        my @kids  = map { $_->{name} eq 'null' && $_->{was} eq 'list' ? $_->{kids}->@* : $_ } $op->{kids}->@*;
        my $what  = pop @kids;
        my $name  = $what->{name} eq 'null' && $what->{was} eq 'rv2cv' ? ( $what->{kids}[0] // {} )->{global} : undef;
        my @items = map { $self->op( $_, $state ) } @kids;
        return () if $state->dead;

        if ( defined $name && grep { $name =~ /(?:^|::)\Q$_\E$/ } @$names ) {
            my $has = $probed{$line}{ 0 + $op } //= [];
            for my $i ( 0 .. $#items ) {
                my $type = $self->scalar_of( $state, $items[$i] );
                $has->[$i] = $has->[$i] ? $has->[$i]->join($type) : $type;
            }
            return type('Scalar');
        }
        $self->give_up('no rule for a call of anything but a sub by its name') if !defined $name;
        my $root = do {
            no strict 'refs';
            defined &$name ? B::svref_2object( \&$name )->ROOT->$* : 0;
        };
        $self->give_up("a call of $name, which is not in the program") if !$sub{$root};
        $changed = 1 if !$calls{$here}{$root}++;
        $self->meet_writes_of( $root, $state );
        my $gives = $gives{$root};
        if ( !$gives ) {    # it has not come back so far, but it may die
            $self->may_die($state);
            $state->kill;
            return ();
        }
        return { scalar => $gives->{scalar}, list => $gives->{list} };
    }

    method meet_writes_of ( $root, $state ) {
        my $vars = $state->vars;
        for my $var ( grep { $self->is_shared($_) } keys %$vars ) {
            my @written = $self->written_by( $var, $root ) or next;
            $vars->{$var} = $vars->{$var}->join(@written);
        }
        return;
    }

    # ---- what is asked

    # The calls that were asked about, as [ line, types ]. One that nothing comes to has None.
    method probes () {
        my @all;
        for my $sub ( values %sub ) {
            my @ops = $sub->{tree};
            while ( my $op = shift @ops ) {
                push @ops, $op->{kids}->@*;
                next if $op->{name} ne 'entersub';
                my @kids = map { $_->{name} eq 'null' && $_->{was} eq 'list' ? $_->{kids}->@* : $_ } $op->{kids}->@*;
                my $name = ( $kids[-1]{kids}[0] // {} )->{global} // next;
                next if !grep { $name =~ /(?:^|::)\Q$_\E$/ } @$names;
                my $types = $probed{ $op->{line} }{ 0 + $op };
                push @all, [ $op->{line}, $types ? map { $_->show } @$types : ('None') x grep { $_->{name} ne 'pushmark' } @kids[ 0 .. $#kids - 1 ] ];
            }
        }
        return sort { $a->[0] <=> $b->[0] } @all;
    }

    %RULE = (
        ( map { $_ => 'nothing' } qw(pushmark nextstate enter) ),
        ( map { $_ => 'variable' } qw(padsv rv2sv gvsv) ),
        ( map { $_ => 'block' } qw(leave scope lineseq leavesub) ),
        ( map { $_ => 'logic' } qw(and or) ),
        ( map { $_ => 'container' } qw(anonlist anonhash) ),
        null => 'null', const => 'constant', undef => 'undefined', sassign => 'assign', emptyavhv => 'empty',
        anoncode => 'code', rv2av => 'array', cond_expr => 'cond', entersub => 'call',
    );
}

1;
