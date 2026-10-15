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
   # Defensive: every current caller (bin/app-server's own _get_args/_query) already
   # guards against an empty querystring before calling this, but keep tolerating undef
   # here too, cheaply, rather than depending on every future caller to guard it upstream.
   $queryString //= '';

   # Split querystring-style arguments, and unescape them
   my %hash = map { uri_unescape($_) } split( /[=&]/, $queryString );

   # Map once more to eliminate any hash key mapping to undef
   return { map { $_ // '' } %hash };
}

1;
