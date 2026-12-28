# ABOUTME: Loads Rhei.xs, which finds the types in a program before it runs.
# ABOUTME: All of the work is in C. This file has the documentation.
package Devel::Rhei;
use v5.44;
use XSLoader;

our $VERSION = '0.001';
XSLoader::load( __PACKAGE__, $VERSION );

1;
