# ABOUTME: Build script for the B-Rhei distribution.
# ABOUTME: Uses ExtUtils::MakeMaker to compile Rhei.xs.
use v5.44;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'B::Rhei',
    VERSION_FROM     => 'lib/B/Rhei.pm',
    ABSTRACT_FROM    => 'lib/B/Rhei.pm',
    AUTHOR           => 'Chris Prather <chris@prather.org>',
    LICENSE          => 'perl_5',
    MIN_PERL_VERSION => '5.044000',
    PREREQ_PM        => { 'B'         => 0 },
    TEST_REQUIRES    => { 'Test2::V0' => 0 },
    META_MERGE       => {
        'meta-spec' => { version => 2 },
        resources   => {
            bugtracker => { web => 'https://github.com/perigrin/perl5-rhei/issues' },
            repository => {
                type => 'git',
                url  => 'https://github.com/perigrin/perl5-rhei.git',
                web  => 'https://github.com/perigrin/perl5-rhei',
            },
        },
    },
);
