# ABOUTME: Runs the shared cases of flow analysis, which are private: RHEI_FLOW_CASES names the directory that has them.
# ABOUTME: The cases on paths must pass. How the other sections do is said, and is no failure.
use v5.44;
use Test2::V0;
use lib 't/lib';
use Run;

my $dir = $ENV{RHEI_FLOW_CASES} or skip_all 'RHEI_FLOW_CASES is not set';
open my $fh, '<', "$dir/flow-cases.md" or die "$dir/flow-cases.md: $!";
my ( @cases, $section, $title, $code );
while ( my $line = <$fh> ) {
    if ( defined $code ) {
        if ( $line =~ /^```/ ) { push @cases, [ $section, $title, $code ]; undef $code }
        else                   { $code .= $line }
    }
    elsif ( $line =~ /^# (.+)/ )           { $section = $1 }
    elsif ( $line =~ /^## (.+)/ )          { $title   = $1 }
    elsif ( $line =~ /^```perl flow\b/ )   { $code    = '' }
}

sub members ($type) { return join ' | ', sort split / \| /, $type }

# What is wrong with the answer for a case, or undef.
sub fault ($code) {
    my ( %want, %at_most, %said, $n );
    my @lines = split /\n/, $code;
    for (@lines) {
        $n++;
        $said{$n} = "$1: $2" if /# (certain|possible): (.*)/;
        s/^(\s*)#([:~]) (\S+)\s+(\S.*)/$1PROBE($3);/ or next;
        ( $2 eq ':' ? \%want : \%at_most )->{$n} = members($4);
    }
    my ( undef, $err ) = run_perl( join( "\n", @lines, '' ), '-c', "-I$dir/flow-lib", '-MDevel::Rhei=PROBE' );
    return 'not checked: it does not compile here' if $err !~ /^FILE types|^(?:certain|possible): /m;
    return $1 if $err =~ /^FILE types (not checked: .*)/m;
    my %got = reverse $err =~ /^PROBE\((.*)\) at FILE line (\d+)\.$/mg;
    for ( sort { $a <=> $b } keys %want ) {
        my $got = members( $got{$_} // 'nothing' );
        return "line $_: $got, not $want{$_}" if $got ne $want{$_};
    }
    # These may be wider than perl shows, so a narrower answer is no fault if perl agrees with it.
    for ( sort { $a <=> $b } keys %at_most ) {
        my $got  = members( $got{$_} // 'nothing' );
        my %may  = map { $_ => 1 } split / \| /, $at_most{$_};
        $may{Int} ||= $may{Num} || $may{Str};    # a member under another
        $may{Num} ||= $may{Str};
        return "line $_: $got, not $at_most{$_}" if grep { !$may{$_} } split / \| /, $got;
        note "line $_: $got, which is narrower than $at_most{$_}" if $got ne $at_most{$_};
    }
    my @missing = missing( join( "\n", @lines, '' ), \%got );
    return "perl disagrees: @missing" if @missing;
    for ( sort { $a <=> $b } keys %said ) {
        return "line $_: does not say $said{$_}" if $err !~ /^@{[ $said{$_} =~ s{: .*}{}r ]}: .*\Q@{[ $said{$_} =~ s{^\w+: }{}r ]}\E.* line $_\.$/m;
    }
    return undef;
}

my %sections;
for my $case (@cases) {
    my ( $section, $title, $code ) = @$case;
    my $fault = fault($code);
    my $count = $sections{$section} //= {};
    $count->{ !defined $fault ? 'pass' : $fault =~ /^not checked/ ? 'not checked' : 'wrong' }++;
    if ( $section eq 'Paths' ) { is $fault, undef, $title }
    elsif ( defined $fault )   { note "$section: $title: $fault" }
}
is $sections{Paths}{pass}, 15, 'all 15 cases on paths pass';
for my $name ( sort keys %sections ) {
    diag "$name: ", join ', ', map {"$sections{$name}{$_} $_"} sort keys $sections{$name}->%*;
}

done_testing;
