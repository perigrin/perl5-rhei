# ABOUTME: Loads Rhei.xs, which finds the types in a program before it runs.
# ABOUTME: All of the work is in C. This file has the documentation.
package Devel::Rhei;
use v5.44;

our $VERSION = '0.004';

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

It also reads the subs that the program calls, those of modules too, with the arguments of each call:

    $ cat -n people.pl
         1  use v5.44;
         2  use List::Util qw(max);
         3
         4  my %age = ( ada => 36, alan => 'unknown' );
         5
         6  sub oldest (%of) {
         7      return max( values %of );
         8  }
         9  say "The oldest is ", oldest(%age);
        10  say "Grace is $age{grace}";

    $ perl -c -MDevel::Rhei people.pl
    possible: Argument isn't numeric in subroutine entry at people.pl line 7.
    certain: Use of uninitialized value $age{"grace"} in concatenation (.) or string at people.pl line 10.

B<It cannot read every program.> If it finds something that it has no rule for, it says so and gives no other
answer. Most large programs still have something like that. See L</LIMITS>.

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

If a sub cannot use what it gets as an argument, the call is what is wrong. So the line says which call, and which argument:

    $ cat -n half.pl
         1  use v5.44;
         2
         3  sub half ($n) {
         4      return $n / 2;
         5  }
         6  say half(8);
         7  say half('eight');

    $ perl -c -MDevel::Rhei half.pl
    certain: argument 1 of half: Argument $n isn't numeric in division (/) at half.pl line 4, called at half.pl line 7.

This is for calls by the name of the sub. For a call of a method, or by a reference, the line is that of the operator in the sub.
It is I<certain> only if the sub comes to that operator whatever happens, and I<possible> if something before it may end the sub or go another way.
One more thing is said here only, as I<possible>: C<Argument $n may be no number>, if the argument is what a group of a pattern
matched, such as C<$1>, and no test proved that it is a number. A test is C<looks_like_number>, a pattern that only a number
matches as a whole, such as C</^\d+$/a>, or a group such as C<(\d+)> in a pattern with C</a>.

=item C<FILE types not checked: WHY at FILE line N.>, status 2

There is something in the program that this module has no rule for. Places that it found before that are not
listed, as what it could not read may change them.

=back

If the program does not compile, there is only what perl says.

Without C<-c>, the answer comes first and then the program runs as it does without this module. Only code that looks into perl itself can
see a difference: a package may have a glob where it had a reference to a sub, and C<$a> and C<$b> are there.

=head1 WHAT IT CHECKS

=over

=item *

What an operator or a function of perl gets: undef, a word where it wants a number, a reference where it wants a number or a
string. The same for the functions of L<List::Util>, L<Scalar::Util>, L<POSIX> and others that are written in C.

=item *

What is used as a reference: undef, or a string under C<strict refs>.

=item *

Calls: too few or too many arguments for a signature, named parameters that are missing or not known, a sub that is
nowhere, a method that no class of the object has, a method of undef.

=item *

An odd number of elements for a hash.

=back

It says nothing about the same faults inside the subs of a module, only about those in the program.

It also says nothing about C<0 + $x>, C<1 * $x>, C<"" . $x> and C<!!$x>, whatever is in C<$x>, although perl may warn there. They do nothing but
convert, so the author has asked for it. The same holds for C<$x + 0>, C<$x - 0>, C<$x * 1>, C<$x / 1> and C<$x . "">.

=head1 SEEING THE TYPES

    perl -c -MDevel::Rhei=PROBE program.pl

C<PROBE> is the name of any sub, but not of a C<my sub>. For each call of a sub with that name, this prints the types that its
arguments have there. The sub need not exist, and a call of it does nothing to the types:

    $ cat -n kinds.pl
         1  use v5.44;
         2  my %count = ( red => 1, blue => 'two' );
         3  my @names = sort keys %count;
         4  my $first = shift @names;
         5  PROBE( $first, $count{red}, $count{green}, \@names );

    $ perl -c -MDevel::Rhei=PROBE kinds.pl
    PROBE(Str, Int, Undef, ArrayRef) at kinds.pl line 5.
    kinds.pl types OK
    kinds.pl syntax OK

The types are C<Undef>, C<True>, C<False>, C<Int>, C<Num>, C<Inf>, C<NaN>, C<Str>, C<DualVar>, C<Glob>,
C<ArrayRef>, C<HashRef>, C<CodeRef>, C<GlobRef>, C<Blessed[...]> for an object, C<Ref> for another reference, C<Scalar> for any of these,
and C<None> where the program never comes. A type that is part of another one in the list is left out: C<Int> is part of C<Num>,
C<Num> of C<Str>, C<False> of C<DualVar>, and C<ArrayRef>, C<HashRef> and C<CodeRef> of C<Ref>. For an argument that is a list,
this is what any of its items may have.

A type may be wider than what can be there. It is never meant to be narrower: that is a bug, so please report it.

=head1 SEEING ALL THE CAUSES

The answer C<types not checked> gives the first cause only. The option C<-causes> goes on after it, and prints them all:

    $ cat -n sum.pl
         1  use v5.44;
         2  my $sum = eval "2 + $ARGV[0]";
         3  reset "a-z";
         4  say $sum;

    $ perl -c -MDevel::Rhei=-causes sum.pl
    sum.pl types not checked: no rule for entereval at sum.pl line 2.
    sum.pl types not checked: no rule for reset at sum.pl line 3.

What cannot be read is then taken for something that gives any value, so nothing else is said about the program. Each
operator gives one cause at most. It does not show causes in code that it cannot find because of another cause.

If the reading comes to the limit of its time or memory, that is one more cause, and then each sub is read once more, by
itself. It does not follow the calls in it, and takes what comes from outside the sub for any value. So it comes to all
the code, except what stands after a C<die> or C<exit> in the same expression. It misses a cause that only the call of a sub
shows, such as the list that an lvalue sub gives in an assignment. And a few of the causes that it then shows may not be there in a full reading, as with a name that is made at run time.

=head1 LIMITS

The answer is C<types not checked> if the program, or a sub of a module that it calls, has one of these:

=over

=item *

String C<eval>, C<tie>, overloaded operators, formats, threads, C<goto LABEL>, code in a pattern,
a handler in C<%SIG> whose name is not known, and a name that is made at run time (C<*{$name}>, C<@{"${class}::ISA"}>,
C<< $class->can($name) >>) if this module does not know each text that it can be. It knows one that is made of constants, also
if a loop goes through a list of them.

=item *

C<require> or C<do> of a file while the program runs, without C<-c>, or if the name of the file is not known, or if C<@INC> or the
directory may have changed by then.

=item *

A file that is read when the program runs, if its C<BEGIN> blocks or C<use> lines use what the program may have changed before,
or use another file that the program reads when it runs, or set a handler. Also a file that code in two packages reads, if it
has code before its own C<package> line, or none: perl compiles it in the package of the code that reads it first.

=item *

An assignment to a glob that this module does not know, to C<*SIG> or C<*ENV>, or of a sub to a name that perl calls itself, such as C<*A::DESTROY>.

=item *

A sub written in C that it has no rule for. It has rules for most of L<List::Util> and L<Scalar::Util>, and for the common functions of L<POSIX>
(C<floor>, C<ceil>, C<fmod>, C<strftime>, C<mktime> and the like, not C<strtol> or C<access>), L<Cwd>, L<Encode>, L<Storable>, L<Time::HiRes>,
L<Data::Dumper>, L<MIME::Base64> and C<Digest::*>.

=item *

C<exit> together with C<defer>, or a print to a handle that nothing opens.

=item *

Code that is nested deeper than the stack of C allows, such as an C<if> with 900 C<elsif>, or as many calls in calls with much in each.

=item *

More data than it can hold: modules that load large tables, or a program that would need more than 512 MB to read.

=back

Other limits:

=over

=item *

Files that the program reads with C<require> or C<do> when it runs are compiled for the check, and not run. But perl runs their
C<use> lines and C<BEGIN> blocks when it compiles them, also for a file that the program would not have read this time. The check
takes the files as they are now. Without C<-c> it reads no such file, as the program itself is still to run.

=item *

It does not see that such a C<BEGIN> block reads C<%INC>, C<$_> or C<$@>.

=item *

Findings are for the program itself. What is wrong in a module or in such a file is not shown.

=item *

A signal may come, and an object may go, at any time. So what a handler in C<%SIG> or a C<DESTROY> writes may be there from the start of the
program to its end, also where the program has just written something else.

=item *

It does not see code that perl removed when it compiled the program, such as the block of C<if (0)>. So the
answer holds for this compile, with its constants and its environment.

=item *

Load it with C<-MDevel::Rhei>. A C<use Devel::Rhei> line in the program comes too late to see what is before it,
so the program is then not checked.

=item *

An argument is no longer followed if the sub writes to the variable that holds it, changes the order of C<@_>, or was read for more than 40 calls, or 12 in a large program.
What is wrong is then said at the operator in the sub.

=item *

Code that it cannot read, such as a method of an object that comes from outside, may change all that it was ever given, and call it. It may
also give back what a callback of the program returned, so a finding about that is I<possible>. The check does not expect that such code
writes to C<$_> or to a variable of the program by its name, gives an object of the program another class, or
blesses what is only inside of what it gets.

=item *

A sub or a method that another sub here calls is read for those calls only. If other files call it too, with other
arguments or in another order, the check does not know. So in a module a type can be too narrow, and a line that
says I<certain> holds only for the calls in that file.

=item *

A sub that is nowhere is no finding if the program asks for it somewhere with C<defined &name>. It is only I<possible> if its package has no
sub here, as another file may bring the package, and that is said once for the package.

=item *

A reference to C<$#{[...]}> leads to undef once the array is gone. The type is still that of a number.

=item *

If one line has two different complaints about the same call, it may give neither.

=item *

C<$x--> where C<$x> is a word sets C<$x> to -1. perl does not warn about that, and this module does not either.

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
