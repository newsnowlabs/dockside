# Profile.pm

# A Profile object, which can be constructed:
#
# 1. By Reservation->new(), when instantiating the encapsulated Profile data structure for a Reservation record
#    loaded from the database;
# 2. By the Data package, which loads the available profiles from the filesystem and stores them in the $PROFILES
#    package global object for later retrieval by Profile->load.

package Profile;

use v5.36;

use JSON;
use Scalar::Util qw(looks_like_number);
use Storable qw(dclone);
use Data qw($CONFIG $HOSTNAME $HOSTINFO);
use Util qw(flog TO_JSON);

################################################################################
# CURRENT VERSION
# ---------------

sub CURRENT_VERSION () {
   return 4;
}

##################
# VERSION UPGRADES
# ----------------

sub versionUpgrade ($self) {
   if($self->version == 0) {
      if(my $routers = delete $self->{'proxy'}) {
         $self->{'routers'} = $routers;
      }
      $self->{'version'}++;
   }

   if($self->version == 1) {
      if(my $unixusers = delete $self->{'users'}) {
         $self->{'unixusers'} = $unixusers;
      }
      $self->{'version'}++;
   }

   if($self->version == 2) {
      $self->{'version'}++;
   }

   if($self->version == 3) {
      $self->{'entrypoint'} = [ $self->{'entrypoint'} ] if $self->{'entrypoint'} && !ref($self->{'entrypoint'});
      $self->{'version'}++;
   }
}

sub applyDefaultsAndFilters ($self) {

   my $applyFilters = sub ($type, $items, $sorttype = 'default') {

      my %matched;
      foreach my $item (@$items) {
         next unless $self->has($type, $item);
         $matched{$item}++;
      }

      my @matched = keys %matched;

      if($sorttype eq 'tag/version') {
         # Simple <tag>/<version> sort function:
         # - prioritises <tag>/latest, sorting <tag> alphanumerically
         # - sorts remaining <tag>/<version> first by <tag>, then by <version> alphanumerically
         return [
            sort {
               my ($abase, $arest) = $a =~ m{^([^/]+)(?:/(.*))?$};
               my ($bbase, $brest) = $b =~ m{^([^/]+)(?:/(.*))?$};

               ((($brest // '') eq 'latest') <=> (($arest // '') eq 'latest'))
               ||
               $abase cmp $bbase
               ||
               ($arest // '') cmp ($brest // '')
            } keys %matched
         ]
      }

      return [sort { $a cmp $b } keys %matched];
   };

   # Routers
   if(my $routers = $self->{'routers'}) {
      for(my $i = 0; $i < @$routers; $i++) {
         $routers->[$i]{'name'} //= $routers->[$i]{'prefixes'}[0] // "router-$i";

         # Define default auth options, if none specified in the profile, to
         # permissible array of auth modes, according to router type.
         $routers->[$i]{'auth'} //= ($routers->[$i]{'type'} =~ /^(ide|ssh)$/) ?
            [ 'owner', 'developer' ] : [ 'user', 'developer', 'public', 'viewer', 'owner' ];

         # Default type
         $routers->[$i]{'type'} //= '';
      }
   }

   # Network
   my @hostNetworks = sort { $a cmp $b } keys %{Containers->containers->{$HOSTNAME}{'inspect'}{'Networks'}};
   $self->{'networks'} = ["*"] unless defined($self->{'networks'});
   $self->{'networks'} = $applyFilters->('network', \@hostNetworks);

   # IDE (global on/off switch)
   # If unspecified in profile, set to value of config.json ide.default, or true.
   $self->{'ide'} //= $CONFIG->{'ide'}{'default'} // 1;

   # IDE (choice of IDE, or 'none' for no IDE / SSH-only)
   $self->{'IDEs'} = ["*"] unless defined($self->{'IDEs'});

   # Exact-match only: '*' (or any wildcard pattern) never implies 'none' - a profile
   # author must opt in to offering 'none' explicitly, since it is never a real,
   # host-installed IDE for the wildcard filter below to match it against.
   my $noneOffered = scalar( grep { $_ eq 'none' } @{$self->{'IDEs'}} );

   if( ! $self->{'ide'} ) {
      # IDE subsystem switched off entirely for this profile (config.json ide.default,
      # or a profile-level "ide": false override): 'none' is the only possible value,
      # regardless of whatever real IDE patterns the profile's own IDEs list names.
      $self->{'IDEs'} = ['none'];
   }
   else {
      $self->{'IDEs'} = $applyFilters->('IDE', $HOSTINFO->{'IDEs'}, 'tag/version');

      # Append 'none' *after* the sort, so it is unconditionally last - this guarantees
      # default_IDE() and the Vue client's naive IDEs[0] selection never pick 'none'
      # unless it is the only element.
      push(@{$self->{'IDEs'}}, 'none') if $noneOffered;
   }

   # Runtimes
   $self->{'runtimes'} = ["*"] unless defined($self->{'runtimes'});
   $self->{'runtimes'} = $applyFilters->('runtime', [keys %{$HOSTINFO->{'docker'}{'Runtimes'}}]);

   # unixusers
   $self->{'unixusers'} = ['dockside'] unless defined($self->{'unixusers'});

   # SSH
   # If unspecified in profile, set to value of config.json default, or true.
   $self->{'ssh'} //= $CONFIG->{'ssh'}{'default'} // 1;
}

################################################################################
# CONFIGURE PACKAGE GLOBALS
# -------------------------

our $PROFILES;

sub Configure ($profiles) {
   $PROFILES = $profiles;
}

################################################################################
# SIMPLE ACCESSORS
# ----------------

sub errors ($self, @error) {
   push( @{ $self->{'errors'} }, [@error] );

   return undef;
}

sub name ($self) {
   return $self->{'name'};
}

sub version ($self) {
   return $self->{'version'};
}

################################################################################
# CONSTRUCTORS AND CLASS METHODS
# ------------------------------

sub names ($class) {
   return keys %$PROFILES;
}

sub load ($class, $profile) {
   return $PROFILES->{$profile};
}

sub new ($class, $data, $validated = 0) {
   # Decode JSON if needed.
   if(!ref($data)) {
      $data = decode_json($data);
   }

   my $self = bless { %$data }, ( ref($class) || $class );

   $self->versionUpgrade();

   # Return early if already validated.
   if( $validated ) {
      return $self;
   }

   # Return early if not valid.
   # An 'errors' property will have been added to $self.
   if( !$self->validate ) {
      return $self;
   }

   # Apply defaults only after validation, as this process assumes a valid data structure.
   # TODO: Are any defaults or filters needed even for validated records?
   # TODO: Should defaults and filters be separated?
   $self->applyDefaultsAndFilters();

   # Add the IDE router unless the profile's resolved IDEs consists entirely of
   # 'none' (nothing to proxy to). Routers can't be added to a reservation
   # post-launch (see Reservation::profile()/Profile->load()), so a profile
   # offering a genuine none-or-real-IDE choice needs the router now, in case a
   # user picks 'none' today and a real IDE later; a profile whose resolved
   # IDEs is simply empty gets one too, for the same reason.
   my @resolvedIDEs = @{ $self->{'IDEs'} // [] };
   my $isNoneOnly = @resolvedIDEs && ! grep { $_ ne 'none' } @resolvedIDEs;
   if( ! $isNoneOnly && ! grep { $_->{'type'} eq 'ide' } @{$self->{'routers'}} ) {
      push(@{$self->{'routers'}}, {
         "name" => 'ide',
         "type" => 'ide',
         "auth" => ['developer', 'owner'],
         "prefixes" => ["ide"],
         "domains" => ["*"],
         "https" => {
            "protocol" => "http", 
            # FIXME: Change to port => $self->spare_port(), once this can be passed to
            # the container IDE launch script.
            "port" => 3131
         },
      });
   }

   # Add the SSH router, if none specified.
   # N.B. Updating config.json .ssh property WON'T cause this to re-evaluate,
   # not without reloading all profiles.
   if( $self->{'ssh'} && ! grep { $_->{'type'} eq 'ssh' } @{$self->{'routers'}} ) {
      push(@{$self->{'routers'}}, {
         "name" => 'ssh',
         "type" => 'ssh',
         "auth" => ['developer', 'owner'],
         "prefixes" => ["ssh"],
         "domains" => ["*"],
         "https" => {
            "protocol" => "http", 
            "port" => $CONFIG->{'ssh'}{'port'}
         },
      });
   }

   return $self;
}

################################################################################
# VALIDATORS
# ----------

sub validate ($self) {
   # Parse/validate data keys one by one, recursively decending with each.

   return undef unless $self->{'active'};

   # A list of allowed properties: a trailing '!' indicates the property is mandatory.
   $self->do_validate(
      '',
      dclone($self),
      qw(
         name=s!
         version=s!
         description=s
         active=b!
         mountIDE=b
         docksideLaunchVersion=n
         routers=@
         runtimes=@
         networks=@
         images=@!
         unixusers=@
         imagePathsFilter=@
         mounts=%
         runDockerInit=b
         dockerArgs=@
         command=@
         entrypoint=@
         metadata
         lxcfs=b
         ssh=b
         userRouters=b
         ide=b
         security=%
         gitURLs=@
         IDEs=@
         options=@
         hooks=%
      )
   );

   return $self->{'errors'} ? 0 : 1;
}

sub _parse_props ($propcodes) {
   my $propsLookup;

   foreach my $propNcode ( @$propcodes ) {
      # Split propNcode into name and code strings
      my ($prop, $codestring) = $propNcode =~ /^([^=]+)(?:=(.*))?$/;
      my %codesLookup;

      # Split code string into an array of 1-char strings
      my @codes = split( //, $codestring // '' );

      # Covert the code array into a hash lookup
      @codesLookup{@codes} = (1) x scalar(@codes);

      $propsLookup->{$prop} = \%codesLookup;
   }

   return $propsLookup;
}

# Validate an Object (not an Array)
# @props is array of expected properties: '!' denotes a mandatory field
sub do_validate ($self, $type, $data, @propcodes) {
   my $props = _parse_props(\@propcodes);
   my @propList = sort { lc($a) cmp lc($b) } keys %$props;
   my $propsString = join( ', ', @propList );
   my $propsRE = join( '|', @propList );

   # This sub only validates Objects, so check passed data is a hash or blessed hash of this package.
   unless( ref($data) eq 'HASH' || ref($data) eq __PACKAGE__ ) {
      return $self->errors( $type, "'$type' must be a JSON Object with the following properties: $propsString" );
   }

   # Check each mandatory 'prop' has been specified.
   foreach my $prop ( @propList ) {
      if( $props->{$prop}->{'!'} && !exists($data->{$prop}) ) {
         $self->errors( $type, sprintf( 'mandatory property "%s" not found', $prop ) );
         next;
      }
   }

   # Check each prop in supplied data
   foreach my $prop ( sort { $a cmp $b } keys %$data ) {

      # Skip the 'errors' pseudo-property
      next if $prop eq 'errors';

      # Check the proposed 'prop' is allowed.
      unless( $prop =~ /^(?:$propsRE)$/ ) {
         $self->errors( $type, sprintf( 'property "%s" unknown, must be one of: %s', $prop, $propsString ) );
         next;
      }

      if( $props->{$prop}->{'@'} && ref($data->{$prop}) ne 'ARRAY' ) {
         $self->errors( $type, sprintf( 'property "%s" must be JSON type Array', $prop ) );
         next;
      }

      if( $props->{$prop}->{'%'} && ref($data->{$prop}) ne 'HASH' ) {
         $self->errors( $type, sprintf( 'property "%s" must be JSON type Object', $prop ) );
         next;
      }

      if( $props->{$prop}->{'b'} && $data->{$prop} != 0 && $data->{$prop} != 1 ) {
         $self->errors( $type, sprintf( 'property "%s" must be JSON type Boolean, not %s', $prop, $data->{$prop} ) );
         next;
      }

      if( $props->{$prop}->{'n'} && ( ref($data->{$prop}) || !looks_like_number($data->{$prop}) ) ) {
         $self->errors( $type, sprintf( 'property "%s" must be JSON type Number, not %s', $prop, $data->{$prop} ) );
         next;
      }

      if( $props->{$prop}->{'s'} && ref($data->{$prop}) ) {
         $self->errors( $type, sprintf( 'property "%s" must be JSON type String', $prop ) );
         next;
      }

      my $sub = 'validate_' .

        # Substitute 'profile' for the first element of the $type string.
        # FIXME: If we're keeping this code, let's lose the 'profile' from each sub name.
        join( '_', 'profile', splice( @{ [ split( /\./, $type ) ] }, 1 ) ) . "_$prop";

      # Remove '[0]', '[1]', etc.
      $sub =~ s/\[\d+\]//g;

      # Replace '-' with '_'.
      # OR FIXME: remove all non-perl-sub-name chars from profiles.json property names.
      $sub =~ s/[^a-zA-Z0-9_]+//g;

      # Uncomment to debug:
      # flog("Profile::do_validate: type=$type; prop=$prop; can($sub)?");

      next unless $self->can($sub);

      # Type-property validation
      $self->$sub( "$type.$prop", $data->{$prop} );
   }

}

# The generic =n code (see do_validate) only rules out a non-number; a version number (see
# Profile::ide_launch_version) is narrower still - a non-negative integer - so this refines it
# beyond what the generic check alone allows (e.g. a negative or fractional value).
sub validate_profile_docksideLaunchVersion ($self, $type, $data) {
   unless( $data =~ /^\d+$/ ) {
      return $self->errors( $type, "must be a non-negative integer" );
   }
}

sub validate_profile_IDEs ($self, $type, $data) {
   unless( ref($data) eq 'ARRAY' ) {
      return $self->errors( $type, "must be an Array" );
   }
}

sub validate_profile_options ($self, $type, $data) {
   unless( ref($data) eq 'ARRAY' ) {
      return $self->errors( $type, "must be an Array" );
   }

   for( my $i = 0; $i < @$data; $i++ ) {
      $self->do_validate( "$type\[$i\]", $data->[$i],
         qw( name=s! label=s! type=s default=s placeholder=s values=@ )
      );

      my $opt = $data->[$i];

      if( ref($opt) ne 'HASH' ) {
         next;
      }

      # Validate 'name': must be alphanumeric + underscore only
      if( defined($opt->{'name'}) && $opt->{'name'} !~ /^[a-zA-Z_][a-zA-Z0-9_]*$/ ) {
         $self->errors( "$type\[$i\].name", "must consist only of letters, digits, and underscores, and begin with a letter or underscore" );
      }

      # Validate 'type': must be 'text', 'select' or 'combo' if specified. 'combo' is
      # like 'select' (a menu of 'values') but also accepts a submitted value outside
      # that list - see User.pm's reservation-options validation, which only rejects
      # out-of-list values for 'select'.
      if( defined($opt->{'type'}) && $opt->{'type'} !~ /^(text|select|combo)$/ ) {
         $self->errors( "$type\[$i\].type", "must be 'text', 'select' or 'combo'" );
      }

      # If type is 'select' or 'combo', 'values' must be a non-empty array
      if( defined($opt->{'type'}) && $opt->{'type'} =~ /^(select|combo)$/ ) {
         unless( ref($opt->{'values'}) eq 'ARRAY' && @{$opt->{'values'}} ) {
            $self->errors( "$type\[$i\].values", "must be a non-empty Array when type is 'select' or 'combo'" );
         }
      }
   }
}

# Reserved lifecycle hook names, namespaced under 'lifecycle:' so they can never
# collide with a custom hook name (custom names forbid ':' entirely - see
# $CUSTOM_HOOK_NAME_RE below). 'lifecycle:launch' and 'lifecycle:start' are
# implemented today - both run once launch-time git/ssh/gh setup completes,
# 'lifecycle:launch' only on this devtainer's true first launch and 'lifecycle:start'
# on every launch including that one (see Reservation::exec), and both are
# re-runnable on demand if their own 'hooks' entry sets 'manual' true - see
# Reservation::run_hook_manual. The remaining names are reserved for
# docs/roadmap.md's broader (unimplemented) lifecycle-hooks ambition
# (stop/rename/periodic), so the schema doesn't need to change shape again when
# those land. Being schema-valid here is independent of being dispatchable:
# run_hook_manual rejects every reserved name except 'lifecycle:launch'/
# 'lifecycle:start' with a "not yet implemented" error regardless of this
# allow-list or 'manual'.
my @RESERVED_LIFECYCLE_HOOKS = map { "lifecycle:$_" } qw( launch start stop rename periodic );

# Custom (non-lifecycle) hook names are free-form: lowercase, start with a letter,
# hyphens allowed but not leading/trailing/doubled - mirrors the devtainer-name slug
# rule (Reservation.pm's validate(), '/^[a-z](?:-[a-z0-9]+|[a-z0-9]+)+$/'). Never
# matches a 'lifecycle:' name, since colons aren't a valid slug character.
my $CUSTOM_HOOK_NAME_RE = qr/^[a-z](?:-[a-z0-9]+|[a-z0-9]+)+$/;

# 'launch:*' is a second reserved namespace, but unlike 'lifecycle:*' it is never
# profile-declarable at all - these names (launch:prep/launch:git/launch:ide) are DED's own
# internal launch-dispatch bookkeeping, written directly into data('hooks') by DED itself, with
# no profile-supplied script involved. The custom-name regex above already rejects any colon, so
# a profile declaring 'hooks.launch:prep' would fail validation regardless - this exists purely
# to give that specific, common-to-guess collision a clear, accurate error instead of the
# generic "invalid hook name" message.
my $RESERVED_LAUNCH_NAME_RE = qr/^launch:/;

# Each hooks.<name> entry is an Object. 'script' is mandatory - the absolute in-image path to
# run. 'manual' - may this hook also be run on demand via 'dockside hook run', in addition to
# its automatic invocation? - is meaningful only on a reserved 'lifecycle:*' entry; custom
# hooks are always manually invocable already (they never auto-fire), so setting 'manual' on
# one would be meaningless and is rejected as a likely mistake. Neither 'manual' nor 'script'
# says anything about whether the *lifecycle event itself* is implemented yet - see
# Reservation::run_hook_manual's separate "is this actually implemented" gate.
sub validate_profile_hooks ($self, $type, $data) {
   unless( ref($data) eq 'HASH' ) {
      return $self->errors( $type, "must be a JSON Object" );
   }

   my %reserved = map { $_ => 1 } @RESERVED_LIFECYCLE_HOOKS;

   foreach my $name ( sort keys %$data ) {
      if( $name =~ $RESERVED_LAUNCH_NAME_RE ) {
         $self->errors( "$type.$name", "'launch:*' names are reserved for Dockside's own " .
            "internal launch dispatch and can never be declared in a profile" );
         next;
      }

      unless( $reserved{$name} || $name =~ $CUSTOM_HOOK_NAME_RE ) {
         $self->errors( "$type.$name", sprintf(
            "invalid hook name - must be a reserved lifecycle hook (%s) or a custom name " .
            "(lowercase, starting with a letter, hyphens allowed but not leading/trailing/doubled)",
            join( ', ', @RESERVED_LIFECYCLE_HOOKS )
         ) );
         next;
      }

      my $entry = $data->{$name};

      unless( ref($entry) eq 'HASH' ) {
         $self->errors( "$type.$name", "must be a JSON Object with a 'script' property" );
         next;
      }

      $self->do_validate( "$type.$name", $entry, qw( script=s! manual=b ) );

      my $script = $entry->{'script'};
      if( defined($script) && length($script) && $script !~ m!^/! ) {
         $self->errors( "$type.$name.script", "must be an absolute path to an executable in the image" );
      }

      if( !$reserved{$name} && exists $entry->{'manual'} ) {
         $self->errors( "$type.$name.manual", "must not be set on a custom (non-lifecycle) hook - custom hooks are always manually invocable" );
      }
   }
}

sub validate_profile_mounts_tmpfs_dst ($self, $type, $data) {
   my $dstRE = '^/';

   $self->errors( $type, "must specify a <dst>" ) unless $data;
   $self->errors( $type, "must specify a <dst> matching /$dstRE/" ) unless $data =~ /$dstRE/;
}

sub validate_profile_mounts_tmpfs ($self, $type, $data) {
   unless( ref($data) eq 'ARRAY' ) {
      return $self->errors( $type, "must be an Array" );
   }

   for( my $i = 0; $i < @$data; $i++ ) {
      $self->do_validate( "$type\[$i\]", $data->[$i], 
         qw( dst=s! tmpfs-size=s tmpfs-mode=s tmpfs-uid=s tmpfs-gid=s tmpfs-noexec=b tmpfs-nosuid=b tmpfs-nodev=b )
      );
   }
}

sub validate_profile_mounts_bind ($self, $type, $data) {
   unless( ref($data) eq 'ARRAY' ) {
      return $self->errors( $type, "must be an Array" );
   }

   for( my $i = 0; $i < @$data; $i++ ) {
      $self->do_validate( "$type\[$i\]", $data->[$i], 
         qw( dst=s! src=s! readonly=b )
      );
   }
}

sub validate_profile_mounts_volume ($self, $type, $data) {
   unless( ref($data) eq 'ARRAY' ) {
      return $self->errors( $type, "must be an Array" );
   }

   for( my $i = 0; $i < @$data; $i++ ) {
      $self->do_validate( "$type\[$i\]", $data->[$i], 
         qw( dst=s! src=s readonly=b )
      );
   }
}

sub validate_profile_mounts ($self, $type, $data) {
   $self->do_validate( $type, $data, qw( tmpfs bind volume ) );
}

sub validate_profile_routers ($self, $type, $data) {
   unless( ref($data) eq 'ARRAY' ) {
      return $self->errors( $type, "must be an Array" );
   }

   for( my $i = 0; $i < @$data; $i++ ) {
      my $router = $data->[$i];
      $self->do_validate( "$type\[$i\]", $router, qw( name=s type=s auth=@ prefixes=@! domains=@! http=% https=% ) );

      # A router's protocol becomes the scheme of the proxy_pass target nginx is handed for it
      # (Reservation::lookup_container_uri), and nginx uses that target verbatim, so a value carrying
      # its own host or path would send the router's traffic wherever the Dockside container can
      # reach. It must be one nginx can proxy to; normalise_router_def enforces the same on the
      # mutation path. do_validate above already reports an http or https block that isn't a Hash.
      foreach my $publicProtocol (qw( http https )) {
         my $proto = $router->{$publicProtocol};
         next unless ref($proto) eq 'HASH' && defined $proto->{'protocol'};
         $self->errors( "$type\[$i\].$publicProtocol.protocol", "must be 'http' or 'https'" )
            unless $proto->{'protocol'} =~ /\Ahttps?\z/;
      }
   }
}

sub validate_profile_unixusers ($self, $type, $data) {
   unless( ref($data) eq 'ARRAY' && @$data >= 1 ) {
      return $self->errors( $type, "must be an Array with at least one username string" );
   }

   my $userRE = '^[a-z_][a-z0-9_-]*$';

   my $i = 0;
   foreach my $user (@$data) {
      if( ref($user) ) {
         $self->errors( "$type\[$i\]", "must be a string" );
         next;
      }

      $self->errors( "$type\[$i\]", "'$user' must match /$userRE/" ) unless $user =~ /$userRE/;
   }
   continue {
      $i++;
   }
}

sub validate_profile_security ($self, $type, $data) {
   $self->do_validate( $type, $data, qw( apparmor seccomp no-new-privileges labels ) );

   if($data->{'labels'}) {
      if( ref($data->{'labels'}) eq 'HASH' ) {
         $self->do_validate( "$type.labels", $data->{'labels'}, qw( user role type level ) );
      }
      elsif( $data->{'labels'} ne 'disable' ) {
         $self->errors( "$type.labels", "must be the string 'disable' or an Object with keys 'user', 'role', 'type', 'level'" );
      }
   }

   if( defined($data->{'no-new-privileges'}) && $data->{'no-new-privileges'} !~ /^[01]$/ ) {
      $self->errors( "$type.no-new-privileges", "must be true or false or '1' or '0', if defined" );
   }
}

################################################################################
# DATA ACCESSORS
# --------------

sub runtimes ($self) {
   return $self->{'runtimes'} // [];
}

sub networks ($self) {
   return $self->{'networks'} // [];
}

sub images ($self) {
   return $self->{'images'} // [];
}

sub gitURLs ($self) {
   return $self->{'gitURLs'} // [];
}

sub IDEs ($self) {
   return $self->{'IDEs'} // [];
}

sub unixusers ($self) {
   return $self->{'unixusers'} // [];
}

sub routers ($self) {
   return $self->{'routers'} // [];
}

sub options ($self) {
   return $self->{'options'} // [];
}

sub hooks ($self) {
   return $self->{'hooks'} // {};
}

sub ssh ($self) {
   return $self->{'ssh'};
}

# Does this profile allow a permission-holding developer to add a brand-new router to a live
# reservation at all? (docs/adr/0008-router-mutation.md) - the one profile-level gate that
# survived review; there is no equivalent per-router flag for *removal*, which needs only the
# addContainerRouter/removeContainerRouter permission + developer standing.
sub userRouters ($self) {
   return $self->{'userRouters'};
}

# N.B. distinct from Reservation's own '{ide}' key (the launch-command config copied
# from $CONFIG->{'ide'} - path/command/env), which lives on a different blessed object.
sub ide ($self) {
   return $self->{'ide'};
}

# Test if Profile property $type contains (or encompasses) value $value.
# Returns 0 if not, non-0 if so.

sub has ($self, $type, $value = '') {
   my $array;

   if($type eq 'image') {
      $array = $self->images;
   }
   elsif($type eq 'gitURL') {
      $array = $self->gitURLs;
   
      # Optional prop: allowed to be '' only if no profile value(s)
      if( @$array == 0 && $value eq '' ) {
         return 1;
      }
   }
   elsif($type eq 'runtime') {
      $array = $self->runtimes;
   }
   elsif($type eq 'network') {
      $array = $self->networks;
   }
   elsif($type eq 'IDE') {
      $array = $self->IDEs;
   }
   elsif($type eq 'unixuser') {
      $array = $self->unixusers;
   }
   elsif($type eq 'router') {
      $array = [ map { $_->{'type'} } @{$self->routers} ];
   }

   # Props allowing wildcard matching
   if($type =~ /^(image|gitURL|runtime|network|IDE)$/) {
      if( @$array == 0 || $value eq '' ) {
         return 0;
      }

      # If $value does not match at least one Profile element pattern, reject it.
      return 0 unless scalar(
         grep { $value =~ /^${_}$/ }
         map {
            my $regex = quotemeta($_);
            $regex =~ s/\\\*/\.\*/g;
            $regex;
         } @$array
      );

      return 1;
   }

   # Properties allowing only exact matching
   return scalar(grep { $_ eq $value } @$array);
}

sub spare_port ($self) {
   my $ports = $self->ports_hash();

   for( my $port = 1024; $port < 32768; $port++ ) {
      return $port unless $ports->{$port};
   }

   return undef;
}

sub ports_hash ($self) {
   my %ports;

   # Compile a unique list of private exposed ports for the profile.
   foreach my $router (@{ $self->routers } ) {
      foreach my $protocol (qw( http https )) {
         $ports{ $router->{$protocol}{'port'} }++ if exists $router->{$protocol}{'port'};
      }
   }

   return \%ports;
}

sub ports ($self) {
   my $ports = $self->ports_hash();

   return keys %$ports;
}

################################################################################
# DEFAULTS DATA ACCESSORS
# -----------------------

sub default_runtime ($self) {
   die "No default runtime available\n" unless @{$self->{'runtimes'}};

   return $self->{'runtimes'}[0];
}

sub default_network ($self) {
   die "No default network found\n" unless @{$self->{'networks'}};

   return $self->{'networks'}[0];
}

sub default_unixuser ($self) {
   die "No default unixuser found\n" unless
      $self->{'unixusers'} && @{$self->{'unixusers'}};

   return $self->{'unixusers'}[0];
}

sub default_image ($self) {
   my @nonWildcardImages = grep { !/\*/ } @{$self->{'images'}};
   return $nonWildcardImages[0] if @nonWildcardImages;

   die "No default image found\n";
}

sub default_gitURL ($self) {
   my @nonWildcardGitURLs = grep { !/\*/ } @{$self->{'gitURLs'}};
   return $nonWildcardGitURLs[0] if @nonWildcardGitURLs;

   # Default gitURL is '' if none is specified
   return '';
}

sub default_IDE ($self) {
   return $self->{'IDEs'}[0] if @{$self->{'IDEs'}};

   # Default IDE is '' if none is specified
   return '';
}

sub default_options ($self) {
   return { map { $_->{'name'} => ($_->{'default'} // '') } @{$self->options} };
}

sub default_command ($self) {
   if(ref($self->{'command'}) eq 'ARRAY') {
      return @{$self->{'command'}};
   }

   if($self->{'command'} ne '') {
      return ($self->{'command'});
   }

   return ();
}

sub entrypoint ($self) {
   return ref($self->{'entrypoint'}) eq 'ARRAY' ? join(' ', @{$self->{'entrypoint'}}) : $self->{'entrypoint'};
}

sub should_mount_ide ($self) {
   return 1 unless exists($self->{'mountIDE'}) && $self->{'mountIDE'} == 0;

   return 0;
}

# A mountIDE:false devtainer supplies its own /opt/dockside (self-installed from its own image
# on launch), unlike mountIDE:true, which bind-mounts the outer Dockside's own IDE volume and so
# always runs the exact same launch.sh the outer does. Only the mountIDE:false case can ever run
# a launch.sh of a different generation than the outer's own - docksideLaunchVersion lets such a
# profile declare which launch.sh interface its devtainer actually speaks, so docker-event-daemon
# can dispatch accordingly instead of assuming its own current interface. Ignored when mountIDE
# is true: that case is always in sync by construction, so no version is meaningful there.
#
# Version 0 is the interface predating the launch:prep/launch:git split (a single monolithic
# launch_ide covering user/sshd/git/IDE setup); version 1 (the default) is the current split
# launch:prep -> {launch:git, launch:ide} interface docker-event-daemon otherwise assumes.
sub ide_launch_version ($self) {
   return $self->{'docksideLaunchVersion'} // 1;
}

sub run_docker_init ($self) {
   return (exists($self->{'runDockerInit'}) && $self->{'runDockerInit'} == 0) ? 0 : 1;
}

sub has_lxcfs_enabled ($self) {
   # Disabled unless lxcfs.mountpoints[] specified in config.json.
   return 0 unless $CONFIG->{'lxcfs'} && ref($CONFIG->{'lxcfs'}{'mountpoints'}) eq 'ARRAY'
      && $CONFIG->{'lxcfs'}{'available'} == 1;

   # If lxcfs.default === true in config.json, disable if profile lxcfs === false
   if( $CONFIG->{'lxcfs'}{'default'} == 1 ) {
      return 0 if exists($self->{'lxcfs'}) && $self->{'lxcfs'} == 0;
   }
   # If lxcfs.default === false in config.json, disable unless profile lxcfs === true
   elsif( $CONFIG->{'lxcfs'}{'default'} == 0 ) {
      return 0 unless exists($self->{'lxcfs'}) && $self->{'lxcfs'} == 1;
   }

   return 1;
}

################################################################################
# CLONE WITH CONSTRAINTS AND SANITISE
# -----------------------------------

# Create and return a sanitised copy of the Profile object.
# Inputs:
# - A Profile object
# - A set of constraints for removing unauthorised resources from the embedded Profile object
# Outputs:
# - A cloned Profile object, with unauthorised resources removed, augmented with 'imageConstraints'.

sub cloneWithConstraints ($self, $constraints) {
   my $clone = dclone($self);

   return $clone->applyConstraints($constraints);
}

sub applyConstraints ($self, $constraints) {
   foreach my $resourceType (qw( runtimes networks auth images IDEs )) {

      # This constraint is defined in User->updateDerivedResourceConstraints.
      # It is assumed all required constraints will have been generated.
      my $resourceConstraints = $constraints->{$resourceType};

      if($resourceType eq 'auth') {

         my $routers;
         foreach my $router (@{$self->routers}) {
            $router->{'auth'} = [
               grep { $resourceConstraints->{$_} // $resourceConstraints->{'*'} } @{$router->{'auth'}}
            ];
         }
      }
      elsif($resourceType eq 'images') {
         $self->{'imageConstraints'} = $resourceConstraints;
      }
      else {
         $self->{$resourceType} = [
            grep { $resourceConstraints->{$_} // $resourceConstraints->{'*'} } @{$self->{$resourceType}}
         ];
      }
   }

   return $self;
}

sub sanitise ($self) {
   foreach my $key (qw( active mounts runDockerInit metadata command entrypoint )) {
      delete $self->{$key};
   }

   return $self;
}

################################################################################
# ERRORS
# -----------------------

sub errorsArray ($self) {
   return map { $_ = ($_->[0] ? "in '$_->[0]', " : '') . $_->[1] } @{ $self->{'errors'} };
}

1;
