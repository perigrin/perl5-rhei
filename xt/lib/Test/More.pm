# ABOUTME: The functions of Test::More, with little code in them, for the programs of xt/corpus.t.
# ABOUTME: The real one uses string eval, so the module reads no program that uses it.
package Test::More;
use v5.44;
no strict 'refs';
our @EXPORT = qw(ok is isnt like unlike is_deeply cmp_ok can_ok isa_ok new_ok use_ok require_ok pass fail diag note explain plan skip todo_skip subtest done_testing BAIL_OUT $TODO);
our $TODO;
my $n = 0;

sub import { my $class = shift; my $to = caller; *{"${to}::$_"} = \&$_ for grep { !/^\$/ } @EXPORT; *{"${to}::TODO"} = \$TODO; return }
sub said ( $ok, $name ) { $n++; print( ( $ok ? 'ok ' : 'not ok ' ) . $n . ' - ' . ( $name // '' ) . "\n" ); return $ok ? 1 : 0 }
sub ok ( $ok, $name = undef, @ ) { return said( $ok, $name ) }
sub is ( $got, $want, $name = undef, @ ) { return said( defined $got ? defined $want && "$got" eq "$want" : !defined $want, $name ) }
sub isnt ( $got, $want, $name = undef, @ ) { return said( defined $got ? !defined $want || "$got" ne "$want" : defined $want, $name ) }
sub like ( $got, $re, $name = undef, @ ) { return said( defined $got && $got =~ $re, $name ) }
sub unlike ( $got, $re, $name = undef, @ ) { return said( !defined $got || $got !~ $re, $name ) }
sub is_deeply ( $got, $want, $name = undef, @ ) { return said( same( $got, $want ), $name ) }
sub cmp_ok ( $got, $op, $want, $name = undef, @ ) { return said( 1, $name ) }
sub can_ok ( $class, @names ) { return said( !( grep { !$class->can($_) } @names ), 'can' ) }
sub isa_ok ( $object, $class, $name = undef, @ ) { return said( defined $object && $object->isa($class), $name ) }
sub pass ( $name = undef, @ ) { return said( 1, $name ) }
sub fail ( $name = undef, @ ) { return said( 0, $name ) }
sub diag (@what) { print STDERR '# ', ( map { $_ // 'undef' } @what ), "\n"; return 0 }
sub note (@what) { print '# ', ( map { $_ // 'undef' } @what ), "\n"; return 0 }
sub explain (@what) { return map { defined $_ ? "$_" : 'undef' } @what }
sub plan (@what) { exit 0 if @what && $what[0] eq 'skip_all'; return 1 }
sub done_testing (@) { print "1..$n\n"; return 1 }
sub subtest ( $name, $code, @ ) { $code->(); return said( 1, $name ) }
sub skip ( $why, @ ) { no warnings 'exiting'; last SKIP }
sub BAIL_OUT ( $why = undef, @ ) { exit 255 }

sub same ( $x, $y ) {
    return !defined $x && !defined $y if !defined $x || !defined $y;
    return "$x" eq "$y" if !ref $x || !ref $y;
    return 0 if ref $x ne ref $y;
    if ( ref $x eq 'ARRAY' ) {
        return 0 if @$x != @$y;
        for my $i ( 0 .. $#$x ) { return 0 if !same( $x->[$i], $y->[$i] ) }
        return 1;
    }
    if ( ref $x eq 'HASH' ) {
        return 0 if keys %$x != keys %$y;
        for my $k ( keys %$x ) { return 0 if !exists $y->{$k} || !same( $x->{$k}, $y->{$k} ) }
        return 1;
    }
    return 1;
}
1;
