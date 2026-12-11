package App;

use v5.36;

use URI::Escape;
use Util qw(flog);
use Data qw($CONFIG);

####################################################################################################
# May be used in future to validate git branch references passed into launching containers.
# RegExp rules based on git-check-ref-format
# my $valid_ref_name = qr%^(?!.*/\.)(?!.*\.\.)(?!/)(?!.*//)(?!.*\@\{)(?!\@$)(?!.*\\)[^\000-\037\177 ~^:?*\[]+/[^\000-\037\177 ~^:?*\[]+(?<!\.lock)(?<!/)(?<!\.)$%;

####################################################################################################

flog({ 'service' => "dockside-app" });
Data::load();

####################################################################################################
#
# Asset/HTML-fragment helpers, reused by bin/app-server's own $c-native
# response helpers (_send_branded_page/_render_spa_shell). All routes are
# handled natively by Mojolicious (bin/app-server); nginx does not perl_require
# this module at all (see Proxy.pm) - only these pure asset/string helpers
# live here.
#

sub get_asset ($filename) {
   return '' if !defined($filename) || $filename =~ /\.\./;
   open( my $FH, '<', "$CONFIG->{'assetsPath'}/$filename" ) || return '';
   local $/;
   my $contents = <$FH>;
   close $FH;
   return $contents;
}

sub get_client_asset ($filename) {
   return '' if !defined($filename) || $filename =~ /\.\./;
   open( my $FH, '<', "$CONFIG->{'clientDistPath'}/$filename" ) || return '';
   local $/;
   my $contents = <$FH>;
   close $FH;
   return $contents;
}

sub get_header ($title = undef) {
   return get_asset('header.html') .
      "   <title>" . ($title // 'Dockside - A dev and staging environment in one - From NewsNow Labs') . "</title>\n" .
      get_asset('gtm.html');
}

####################################################################################################

sub log_status ($sub, $json) {
   flog("$sub: " . $json->{'msg'});

   return $json;
}

####################################################################################################

sub split_args ($queryString) {
   # $queryString is undef whenever the request URL has no query string at all;
   # treat that the same as an empty string.
   $queryString //= '';

   # Split into '&'-separated pairs, each pair at its first '=', and unescape both halves. A
   # pair with nothing after its '=' ('key='), or with no '=' at all ('key'), maps the key to ''.
   return { map {
      my ( $k, $v ) = split( /=/, $_, 2 );
      ( uri_unescape($k), uri_unescape( $v // '' ) )
   } grep { length } split( /&/, $queryString ) };
}

1;
