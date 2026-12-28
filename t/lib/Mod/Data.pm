# ABOUTME: A module for t/modules.t: subs that use lexicals and package variables of their file.
# ABOUTME: What these hold when the program starts was put there while the module was loaded.
package Mod::Data;
use v5.44;

our ( $count, @list, %table ) = (1);
@list  = ( 1, [], 'three' );
%table = ( a => 1, b => { c => [] }, code => sub { return [ $_[0] ] } );
my $kept;
my $data   = { n => 1, list => [ 1, 2 ] };
my @makers = map { my $n = $_ ? [] : 1; sub { return $n } } 0, 1;
my $object = bless { size => 7 }, 'Mod::Data::Thing';
my $number = 5;

sub count       { return $count }
sub keep ($x)   { my $was = $kept; $kept = $x; return $was }
sub data        { return $data }
sub maker ($i)  { return $i ? $makers[1] : $makers[0] }
sub first_maker { return $makers[0] }
sub thing       { return $object }
sub number      { return $number }
sub renumber    { $number = [ $_[0] ]; return }
sub set         { $_[0] = {}; return }
sub twice       { state $n = 0; return $n++ ? 'more' : [] }
sub odd         { return pack 'x' x 3 if @_ > 100; no strict 'refs'; return *{"x$_[0]"} }

package Mod::Data::Thing;
sub size ($self) { return $self->{size} }

1;
