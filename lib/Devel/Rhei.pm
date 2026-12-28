# ABOUTME: Loads Rhei.xs, which finds the types in a program before it runs.
# ABOUTME: All of the work is in C. This file has the documentation.
package Devel::Rhei;
use v5.44;

our $VERSION = '0.001';

# XSLoader would load strict too, and so hide that the program forgot to. These functions are in perl itself.
{
    package DynaLoader;
    local $!;    # the search sets it, and perl ends with it as the status if the program does not compile
    boot_DynaLoader('DynaLoader') if defined &boot_DynaLoader && !defined &dl_error;
    my ($file) = grep { -f } map { my $dir = $_; map { "$dir/auto/Devel/Rhei/Rhei.$_" } qw(so bundle xs.dll dll) } grep { !ref } @INC;
    die "Devel::Rhei: its C code is not in \@INC (\@INC has: @INC)\n" if !$file;
    my $lib  = dl_load_file( $file, 0 )                     or die "Devel::Rhei: $file: ", dl_error(), "\n";
    my $boot = dl_find_symbol( $lib, 'boot_Devel__Rhei' ) or die "Devel::Rhei: $file: ", dl_error(), "\n";
    dl_install_xsub( 'Devel::Rhei::bootstrap', $boot, $file )->( 'Devel::Rhei', $VERSION );
}

1;

__END__

=encoding UTF-8

=head1 NAME

Devel::Rhei - find the type of each variable, and the values perl converts badly, before a program runs

=head1 SYNOPSIS

    $ cat -n total.pl
         1  use v5.44;
         2  my $total;
         3  $total = 10 if @ARGV;
         4  say $total * 2;

    $ perl -c -MDevel::Rhei total.pl
    possible: Use of uninitialized value $total in multiplication (*) at total.pl line 4.

=head1 DESCRIPTION

C<perl -c> says whether perl can read a program. C<perl -c -MDevel::Rhei> also says whether there is a place
where perl makes a bad value because it converts one that does not fit: undef in a sum, a word as a number, a
reference printed as an address.

It reads the ops that perl compiled the program to, and has no parser of its own. It follows each variable
through the program, so a variable may have one type on one line and another on the next.

B<This is a first version, and it can read only simple programs.> If it finds something that it has no rule
for, it says so and gives no other answer. Most real programs have something like that. See L</LIMITS>.

B<Do not use it on code you do not trust.> Like C<perl -c>, it runs the C<BEGIN> blocks and C<use> lines of the
program.

=head1 ANSWERS

The answer goes to STDERR. With C<-c> it also sets the exit status:

=over

=item C<FILE types OK>, status 0

All of the program was read, and nothing was found. That does not say that the program is right.

=item A line for each place, status 1

    certain: Use of uninitialized value $x in addition (+) at FILE line 3.
    possible: Argument $x isn't numeric in addition (+) at FILE line 5.
    certain: Reference $x used as a number in numeric gt (>) at FILE line 7.

I<certain>: no value that can come to this place fits. If the program comes there, it goes wrong.
After perl has used a word as a number it keeps the number with the word, and does not warn again. So only the
first use in a row is listed. If the variable is one that several subs use, each place is listed, as I<possible>.

I<possible>: some values that can come there fit, and some do not. This is said only of an undef, a word or a
reference that the program itself makes. Of a value from outside, such as one from C<@ARGV>, nothing is said.

The first two are warnings that perl gives when the program runs, if warnings are on. perl does not warn about
the third.

=item C<FILE types not checked: WHY at FILE line N.>, status 2

There is something in the program that this module has no rule for. Places that it found before that are not
listed, as what it could not read may change them.

=back

If the program does not compile, there is only what perl says.

Without C<-c>, the answer comes first and then the program runs as it does without this module.

=head1 WHAT IT CHECKS

What an operator gets, in: arithmetic (C<+ - * / % **>, C<++>, C<-->, unary minus), comparisons of numbers and
of strings, C<.> and strings with variables in them, C<print> and C<say>, and the forms of these with C<=>.

=head1 SEEING THE TYPES

    perl -c -MDevel::Rhei=PROBE program.pl

C<PROBE> is the name of any sub. For each call of a sub with that name, this prints the types that its
arguments have there. The sub need not exist, and a call of it does nothing to the types:

    PROBE(Int | Undef) at program.pl line 4.

The types are C<Undef>, C<True>, C<False>, C<Int>, C<Num>, C<Inf>, C<NaN>, C<Str>, C<DualVar>, C<Glob>,
C<ArrayRef>, C<HashRef>, C<CodeRef>, C<Ref> for another reference, C<Scalar> for any of these, and C<None> where
the program never comes. A type that is part of another one in the list is left out: C<Int> is part of C<Num>,
C<Num> of C<Str>, C<False> of C<DualVar>, and C<ArrayRef>, C<HashRef> and C<CodeRef> of C<Ref>. For an argument that is a list,
this is what any of its items may have.

A type may be wider than what can be there. It is never meant to be narrower: that is a bug, so please report it.

=head1 LIMITS

=over

=item *

It knows scalar variables, C<my>, C<our> and C<local>; assignment; C<if>, loops, C<last>, C<next>, C<redo>;
C<eval> blocks, C<die>, C<exit>, C<defer>; and calls of subs in the same file that take no arguments. It does
not know signatures, C<@_>, arrays, hashes, references to variables, closures that are called, objects, regular
expressions, C<defined>, or most of perl's functions.

=item *

It does not see code that perl removed when it compiled the program, such as the block of C<if (0)>. So the
answer holds for this compile, with its constants and its environment.

=item *

It does not check a program with a C<BEGIN> block of its own, one with both C<exit> and C<defer>, or one that
prints to a handle that is not open when the program has compiled. C<use> lines are fine.

=item *

It does not see code in modules. A program that calls a sub in a module is not checked. Nor is one whose modules
leave something behind that runs later: a handler in C<%SIG>, a tied variable, or an C<INIT> block.

=item *

Load it with C<-MDevel::Rhei>. A C<use Devel::Rhei> line in the program comes too late to see what is before it,
so the program is then not checked.

=item *

C<$x--> where C<$x> is a word sets C<$x> to -1. perl does not warn about that, and this module does not yet
either.

=item *

It is for perl 5.44, as it depends on how that perl compiles a program.

=back

=head1 SEE ALSO

L<B::Concise> shows the ops. L<Type::Tiny> and L<Params::Check> check values when a program runs.

=head1 AUTHOR

Chris Prather <chris@prather.org>

=head1 LICENCE

This is free software. You can use it under the same terms as Perl 5 itself.

=cut
