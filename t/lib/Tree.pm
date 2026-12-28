# ABOUTME: Prints what B::Rhei::Optree copied from the program, one op to a line.
# ABOUTME: For t/optree.t. It prints at the end of the run, when perl has long changed the ops themselves.
package Tree;
use v5.44;
use B::Rhei ();

sub show ( $op, $depth ) {
    my @more = map { defined $op->{$_} ? "$_=$op->{$_}" : () } qw(was label line);
    push @more, "var=" . ( $op->{var} =~ s/:.*//r ) if defined $op->{var};
    push @more, "id=$op->{var}"                     if defined $op->{var};
    push @more, "global=$op->{global}"              if defined $op->{global};
    push @more, 'const=' . ( $op->{const} // 'undef' ) if exists $op->{const};
    say STDERR join ' ', '  ' x $depth . $op->{name}, @more;
    show( $_, $depth + 1 ) for $op->{kids}->@*;
}

END {
    for my $sub (@B::Rhei::captured) {
        next if ( $sub->{file} // 'program.pl' ) !~ /program\.pl/;
        say STDERR "== $sub->{kind} $sub->{name}", $sub->{failed} ? " failed: $sub->{failed}" : '';
        show( $sub->{tree}, 1 ) if $sub->{tree};
    }
}
1;
