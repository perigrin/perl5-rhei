# ABOUTME: Makes the copying of ops fail.
# ABOUTME: For t/optree.t: a failure must be on record.
package Breaks;
use v5.44;
use B::Rhei ();
no warnings 'redefine';
*B::Rhei::Optree::copy_op = sub { die "it broke\n" };
1;
