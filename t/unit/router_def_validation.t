use v5.36;
use FindBin;
use lib "$FindBin::Bin/../../app/server/lib", "$FindBin::Bin/../stubs";
use Reservation;
use Test::More;

# A router's protocol and port are rendered into the proxy_pass target nginx uses verbatim, so
# normalise_router_def accepts each only as a whole value: a trailing newline, or a scheme that
# carries its own host, is refused.

sub router (%public) {
   return { 'prefixes' => ['www'], 'auth' => ['owner'], %public };
}

# Returns the refusal message, or undef when the definition is accepted.
sub refusal ($def) {
   eval { Reservation::normalise_router_def( $def, [] ); 1 } and return undef;
   my $err = $@;
   return ref($err) && $err->can('msg') ? $err->msg : "$err";
}

my $ok = Reservation::normalise_router_def( router( 'https' => { 'protocol' => 'http', 'port' => '8080' } ), [] );
is( $ok->{'https'}{'protocol'}, 'http', 'a plain http protocol is accepted' );
is( $ok->{'https'}{'port'}, 8080, 'a plain port is accepted as a number' );

like( refusal( router( 'https' => { 'protocol' => "https\n", 'port' => 443 } ) ),
   qr/must be 'http' or 'https'/, 'a protocol with a trailing newline is refused' );

like( refusal( router( 'http' => { 'protocol' => 'http://other.example/x', 'port' => 80 } ) ),
   qr/must be 'http' or 'https'/, 'a protocol carrying its own host is refused' );

like( refusal( router( 'https' => { 'protocol' => 'http', 'port' => "80\n" } ) ),
   qr/must be an integer between 1 and 65535/, 'a port with a trailing newline is refused' );

done_testing;
