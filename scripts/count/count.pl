# ABOUTME: Counts where the time of a check goes: builds a copy of the module with the count in it, runs it on files, and sums it up.
# ABOUTME: perl scripts/count/count.pl --out DIR --lib DIR FILE... (see README.md)
use v5.44;
use File::Basename qw(dirname);
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Spec;
use Getopt::Long;

my ( $out, $lib, $jobs, $only_sum ) = ( undef, undef, 3 );
GetOptions( 'out=s' => \$out, 'lib=s' => \$lib, 'jobs=i' => \$jobs, 'sum' => \$only_sum ) && $out && ( $only_sum || $lib && @ARGV )
    or die "usage: count.pl --out DIR --lib DIR [--jobs N] FILE...   (each FILE from the lib directory on)\n       count.pl --out DIR --sum\n";
$_ = File::Spec->rel2abs($_) for grep defined, $out, $lib;
my $here = File::Spec->rel2abs( dirname(__FILE__) );
my @kinds = qw(first settle follow_again shared_again args state join anytime other);

if ( !$only_sum ) {
    -e "$out/time" and die "$out has a count already: give a new directory, or --sum\n";
    build();
    run( 'time',  0, $jobs );
    run( 'calls', 1, $jobs );
    run( 'reads', 2, $jobs );
}
sum_time( glob "$out/time/*" );
sum_calls( glob "$out/calls/*" );
sum_patterns( glob "$out/calls/*" );
sum_reads( glob "$out/reads/*" );

sub build {
    make_path("$out/build/lib/Devel");
    copy( "$here/../../$_", "$out/build/$_" ) or die "$_: $!" for qw(Makefile.PL lib/Devel/Rhei.pm);
    system("'$^X' '$here/patch.pl' '$here/../../Rhei.xs' > '$out/build/Rhei.xs'") == 0 or die "Rhei.xs has changed where the count goes in\n";
    system("cd '$out/build' && '$^X' Makefile.PL >make.log 2>&1 && make >>make.log 2>&1") == 0 or die "see $out/build/make.log\n";
}

# The first runs measure the time, so the calls are looked at in runs of their own.
sub run ( $what, $calls, $jobs ) {
    make_path("$out/$what");
    my $running = 0;
    for my $file (@ARGV) {
        wait(), $running-- if $running == $jobs;
        defined( my $pid = fork ) or die "fork: $!";
        $running++, next if $pid;
        open STDOUT, '>', "$out/$what/" . $file =~ tr{/}{_}r or die $!;
        open STDERR, '>&', \*STDOUT or die $!;
        $ENV{CNT_CALLS} = 1 if $calls == 1;
        $ENV{CNT_READS} = 1 if $calls == 2;
        alarm 400;
        exec $^X, "-I$out/build/blib/lib", "-I$out/build/blib/arch", "-I$lib", '-MDevel::Rhei', '-c', "$lib/$file" or die $!;
    }
    1 while wait() > 0;
}

# The lines of the count, each a list. A program that loads files when it runs is read more than once.
sub lines_of ($path) {
    open my $in, '<', $path or die "$path: $!";
    return map { chomp; [ split /\t/ ] } grep /^CNT /, <$in>;
}

sub sum_time (@paths) {
    my ( %all, $all );
    printf "%-46s %5s" . ' %6s' x 9 . "  %s\n", 'share of the time', 'sec', qw(first settl follo share args state join any other), 'ends with';
    for my $path (@paths) {
        my ( %t, $seconds, $why );
        for ( lines_of($path) ) {
            my ( $kind, @f ) = @$_;
            ( $seconds, $why ) = ( ( $seconds // 0 ) + $f[0], $f[1] ) if $kind eq 'CNT end';
            $t{ $f[0] } += $f[1] if $kind eq 'CNT cat';
        }
        my $sum = 0;
        $sum += $_ for values %t;
        say( $path =~ s{.*/}{}r . ': no count, or too short to measure' ), next if !$sum;
        $all{$_} += $t{$_} for @kinds;
        $all += $sum;
        printf "%-46s %5.0f" . ' %5.1f%%' x 9 . "  %s\n", $path =~ s{.*/}{}r, $seconds, ( map 100 * $t{$_} / $sum, @kinds ), $why =~ s/ at .*//r;
    }
    printf "%-46s %5.0f" . ' %5.1f%%' x 9 . "\n", 'all', $all, map 100 * $all{$_} / $all, @kinds if $all;
}

sub sum_calls (@paths) {
    printf "\n%-46s %9s %7s %7s %7s\n", 'share of the calls looked at', 'calls', 'overlap', 'tested', 'either';
    for my $path (@paths) {
        my ( @pairs, %n );
        for ( lines_of($path) ) {
            my ( $kind, @f ) = @$_;
            @pairs = () if $kind eq 'CNT end' && $f[1] eq 'MORE FILES';
            push @pairs, \@f if $kind eq 'CNT pair';
        }
        for (@pairs) {
            my ( undef, $calls, $looked, $places, $tests ) = @$_;
            $n{all} += $calls;
            next if !$looked;
            my $overlap = $places =~ /1.?\z/;    # (the last two: a place that two ways lead to is written)
            my $tested  = $tests =~ /1/;
            $n{looked}  += $calls;
            $n{overlap} += $calls if $overlap;
            $n{tested}  += $calls if $tested;
            $n{either}  += $calls if $overlap || $tested;
        }
        next if !$n{looked};
        printf "%-46s %9d" . ' %6.0f%%' x 3 . "\n", $path =~ s{.*/}{}r, $n{all}, map 100 * ( $n{$_} // 0 ) / $n{looked}, qw(overlap tested either);
    }
}

# How many patterns the calls of a sub have, and how many calls have one of its first N.
sub sum_patterns (@paths) {
    my @what   = ( 'what leads to the same', 'how tests come out', 'what it calls', 'the pattern: all three', 'and the types', 'and the constants' );
    my @limits = ( 1, 2, 4, 8, 16 );
    for my $only ( 0, 1 ) {
        my ( @n, @served, @some, $calls );
        for my $path (@paths) {
            my @subs;
            for ( lines_of($path) ) {
                my ( $kind, @f ) = @$_;
                @subs = () if $kind eq 'CNT end' && $f[1] eq 'MORE FILES';
                push @subs, \@f if $kind eq 'CNT pattern';
            }
            for (@subs) {
                my ( undef, $does_call, @kinds ) = @$_;
                pop @kinds;    # its name
                next if $only && $does_call;
                for my $i ( keys @kinds ) {
                    my @calls = split /,/, $kinds[$i];
                    push $n[$i]->@*, scalar @calls;
                    for my $at ( keys @calls ) {
                        $calls += $calls[$at] if !$i;
                        $served[$i][$_] += $calls[$at] for grep { $at < $limits[$_] } keys @limits;
                    }
                }
            }
        }
        next if !$calls;
        printf "\n%-28s %7s %6s %6s %6s  %s\n", $only ? 'subs that call nothing' : 'patterns of each sub', 'subs', 'median', '90%', 'most', join ' ', map "first $_:", @limits;
        for my $i ( keys @n ) {
            my @sorted = sort { $a <=> $b } $n[$i]->@*;
            printf "%-28s %7d %6d %6d %6d  %s\n", $what[$i], scalar @sorted, $sorted[ @sorted / 2 ], $sorted[ @sorted * .9 ], $sorted[-1],
                join ' ', map sprintf( "%*.0f%%", length("first $limits[$_]:") - 1, 100 * $served[$i][$_] / $calls ), keys @limits;
        }
    }
}

# Subs that call nothing, with each call followed: how many different things they find in what they read.
sub sum_reads (@paths) {
    my ( @n, $readings );
    my %first = map { $_ => 0 } 1, 2, 4, 8, 16;
    for my $path (@paths) {
        my @subs;
        for ( lines_of($path) ) {
            my ( $kind, @f ) = @$_;
            @subs = () if $kind eq 'CNT end' && $f[1] eq 'MORE FILES';
            push @subs, [ split /,/, $f[3] ] if $kind eq 'CNT deep';    # with the constants
        }
        for my $calls (@subs) {
            push @n, scalar @$calls;
            for my $at ( keys @$calls ) {
                $readings += $calls->[$at];
                $first{$_} += $calls->[$at] for grep { $at < $_ } keys %first;
            }
        }
    }
    return if !$readings;
    @n = sort { $a <=> $b } @n;
    my $all = 0;
    $all += $_ for @n;
    printf "\nwhat subs that call nothing read: %d subs, %d readings, %d of them different; for each sub: median %d, 90%% %d, most %d\n", scalar @n, $readings, $all, $n[ @n / 2 ], $n[ @n * .9 ], $n[-1];
    say join ', ', map sprintf( 'first %d: %.0f%%', $_, 100 * $first{$_} / $readings ), sort { $a <=> $b } keys %first;
}
