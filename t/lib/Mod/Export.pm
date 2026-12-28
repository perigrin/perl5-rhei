# ABOUTME: A module for t/modules.t that puts subs and a variable into the package that uses it.
# ABOUTME: One sub is not in the file: it is made while the module is loaded.
package Mod::Export;
use v5.44;
use Exporter 'import';
our @EXPORT_OK = qw(name $shared made ARRAY LIST);
our $shared    = 'text';
use constant { ARRAY => [ 1, 'two' ], LIST => 3 };

sub name { return 'name' }
{ no strict 'refs'; my $n = []; *{'made'} = sub { return $n } }

1;
