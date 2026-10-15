use v5.36;
use FindBin;
use lib "$FindBin::Bin/../../app/server/lib";
use File::Temp qw(tempdir);
use JSON::XS ();
use Test::More;

use App::ClientBuild;

# Each case writes a new file and renames it over the manifest, as a build's fresh dist/ folder
# replaces the old one, so every case presents a manifest the helper has not yet read.
my $dist = tempdir( CLEANUP => 1 );
my $n    = 0;

sub write_manifest ($text) {
   my $tmp = "$dist/manifest.json." . ++$n;
   open( my $fh, '>', $tmp ) or die $!;
   print $fh $text;
   close($fh);
   rename( $tmp, "$dist/manifest.json" ) or die $!;
}

sub entry_error () {
   my $entry = eval { App::ClientBuild::entry($dist) };
   return $entry ? undef : $@;
}

# The shape the client build writes: the entry, a lazily loaded chunk that imports it, and
# entries for every other built file.
my $BUILD = <<'EOF';
{
  "src/index.js": {"file": "assets/index-DNuNvdeW.js", "name": "index", "src": "src/index.js",
                   "isEntry": true, "dynamicImports": ["src/components/admin/AdminMain.vue"],
                   "css": ["assets/index-xkDbu0nA.css"]},
  "src/components/admin/AdminMain.vue": {"file": "assets/AdminMain-enbm56xt.js", "isDynamicEntry": true,
                   "imports": ["src/index.js"], "css": ["assets/AdminMain-D23Jo_3n.css"]},
  "node_modules/@fontsource/ibm-plex-sans/files/ibm-plex-sans-latin-400-normal.woff2":
                  {"file": "assets/ibm-plex-sans-latin-400-normal-CDDApCn2.woff2"}
}
EOF

like( entry_error(), qr/manifest missing/, 'a missing manifest dies, naming the problem' );

write_manifest($BUILD);
my $entry = App::ClientBuild::entry($dist);
is_deeply(
   $entry,
   { 'js' => '/assets/index-DNuNvdeW.js', 'css' => ['/assets/index-xkDbu0nA.css'] },
   'the entry module and its own stylesheet, not a lazily loaded chunk\'s'
);
is( App::ClientBuild::entry($dist), $entry, 'an unchanged manifest is served from the per-process cache' );

write_manifest('{"src/index.js": {"file": "assets/index-NEW.js", "isEntry": true, "css": ["assets/index-NEW.css"]}}');
is( App::ClientBuild::entry($dist)->{'js'}, '/assets/index-NEW.js', 'a rebuilt manifest is read again' );

write_manifest('{"src/index.js": {"file": "assets/index-NEW.js", "isEn');
like( entry_error(), qr/not a JSON object/, 'a half-written manifest dies' );
write_manifest('{"src/index.js": {"file": "assets/index-AGAIN.js", "isEntry": true}}');
is( App::ClientBuild::entry($dist)->{'js'}, '/assets/index-AGAIN.js', 'and is not kept: the next good manifest is read' );
is_deeply( App::ClientBuild::entry($dist)->{'css'}, [], 'an entry with no stylesheets gives an empty list' );

write_manifest('[]');
like( entry_error(), qr/not a JSON object/, 'a manifest that is not an object dies' );

write_manifest('{"a": {"file": "assets/a.js", "isEntry": true}, "b": {"file": "assets/b.js", "isEntry": true}}');
like( entry_error(), qr/names 2 entry modules/, 'two entry modules are rejected' );
write_manifest('{"a": {"file": "assets/a.js"}}');
like( entry_error(), qr/names 0 entry modules/, 'no entry module is rejected' );

foreach my $case (
   [ 'assets/../../etc/passwd',        'a path that leaves assets/' ],
   [ 'assets/sub/index.js',            'a nested path' ],
   [ 'index.js',                       'a file outside assets/' ],
   [ 'assets/x.js"><script>',          'markup that would break out of the attribute' ],
   )
{
   my ( $file, $what ) = @$case;
   write_manifest( JSON::XS->new->encode( { 'e' => { 'file' => $file, 'isEntry' => JSON::XS::true } } ) );
   like( entry_error(), qr/unexpected file/, "an entry file name with $what is rejected" );
}
write_manifest('{"e": {"file": "assets/e.js", "isEntry": true, "css": ["https://elsewhere.example/x.css"]}}');
like( entry_error(), qr/unexpected file/, 'a stylesheet on another site is rejected' );
write_manifest('{"e": {"file": {"nested": 1}, "isEntry": true}}');
like( entry_error(), qr/unexpected file/, 'a file name that is not a string is rejected' );

done_testing();
