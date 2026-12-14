# Setup, configuration and administration

Dockside configuration (config), database (db), cache, and SSL certificates (certs) are stored in /data in the dockside container, and at corresponding locations within any /data-bind-mounted host directory, such as `~/.dockside/`.

Here is the `config/` subfolder hierarchy:

```
config/
  config.json
  users.json
  roles.json
  passwd
  profiles/
    250-git-repo.json
    300-nginx.json
    400-linux.json
    900-dockside.json
    ...
```

The Launch menu lists profiles in the order of their file names, so the number at the start of a name sets a profile's place in the menu, and the whole name, without `.json`, is the profile's id. A new launch form starts on the first profile, and the Welcome card offers the first ten. The example profiles use these ranges, leaving room to add a profile between two others:

| Range | Used for | Examples |
|---|---|---|
| 000-099 | **Your own profiles**, for your organisation's applications and their bespoke requirements. No example profile uses this range, so yours list first. | |
| 100s | Applications you configure and use, one number each | `100-ghost`, `101-wordpress` |
| 200s | Development frameworks you edit the source of, in steps of ten between frameworks, with the numbers between for variations of one, then a profile that clones a Git repository of your choice, and, in steps of five after it, profiles that switch a repository's branch from an entrypoint or a lifecycle hook | `200-react-nextjs`, `210-vue`, `220-jekyll`, `250-git-repo`, `255-git-clone-entrypoint` |
| 300s | Stock servers | `300-nginx` |
| 400s | Stock operating-system images | `400-linux`, `450-linux-other-architectures` |
| 900s | Profiles that run Dockside itself, for developing Dockside, in steps of five; and, last, Dockside's own website | `900-dockside`, `990-dockside-website` |

Dockside automatically checks for and reloads all configuration `.json` files when it finds they have changed. If errors are found within any file, the file will be ignored, and any preexisting file contents retaining in memory will be used, until such time as the file errors are fixed.

Dockside `.json` files are allowed to contain JavaScript-style `//` comments.

## Security model

Dockside aims to secure host resources such that they may only be used by registered Dockside users as permitted by the user's User record, the Role record corresponding to their role, and by the specification of the Profiles they are permitted to deploy.

As such, registered users are only able to:
1. deploy devtainers if specifically permitted to do so;
2. deploy devtainers from profiles they have been granted access to;
3. deploy or use resources explicitly specified within the profile;
4. deploy or use resources explicitly specified (and not barred by) by their user record or by the role record corresponding to their role.

Read on, to learn about [Profiles](#profiles), [Users](#users) and [Roles](#roles).

> **N.B. For avoidance of doubt, non-registered users may not access the Dockside UI, and may not deploy or configure devtainers. But, non-registered 'users' may access a non-IDE service running within a devtainer if the router auth/access level has been set to `public`.**

## Profiles

Profile `.json` files specify the broad types of devtainer that may be launched within Dockside, and each profile specifies the precise nature of the devtainer and the range of parameters which a user is allowed to customise.

A team admin is expected to preconfigure the available profiles to meet the needs of their development team.

A profile allows the specification of the available user choices for the following Docker container properties: images, bind-mounts, volume-mounts and tmpfs-mounts, networks, runtimes, launch commands.

> N.B. The available choices when a user launches/creates/edits a devtainer are always subject to the choices allowed that user in their user record. The available operations are always subject to the permissions granted to that user in their user record.

A profile also allow the specification of Dockside _routers_, which dictate how external HTTP(S) requests are mapped to internal HTTP(S) requests to devtainer services launched from the profile, and what access level(s) a user (who may or may not be a Dockside user) must have in order to access the service.

For insight into the profile object structure, examine the example profiles provided within `config/profiles/`. Profiles are normally managed through the **Admin UI** (`/admin/profiles`, requires the `manageProfiles` permission) or the `dockside profile` CLI commands (`list`/`get`/`create`/`edit`/`remove`/`rename`); you can also modify or add `.json` files within `config/profiles/` directly as an advanced/offline method (Dockside auto-reloads them).

The currently-supported root properties within a profile are:

| property | description | optional/mandatory | default | example |
| - | - | - | - | - |
| version | version of the profile object schema used | mandatory | N/A | `2` |
| name | displayed name within the UI | mandatory | N/A | `Dockside`
| description | currently for informational use only, may be displayed within UI at later date | optional | `""` | `"Dockside devtainer with built-in IDE"`
| active | must be set to `true` or the profile will be ignored | mandatory | `false` | `true` |
| [routers](#profile-routers) | [array] preconfigured services | optional | `[]` | `[{"name": "dockside", "prefixes": [ "www" ], "domains": [ "*" ], "auth": [ "developer", "owner", "viewer", "user", "public" ], "https": { "protocol": "https", "port": 443 } }]`
| networks | allowed docker networks | optional | `["*"]` (allow any networks connected to the Dockside container) | `["bridge"]` or `["*"]`
| runtimes | allowed docker runtimes | optional | `["*"]` (allow any runtimes available on the host's Docker daemon) | `["runc", "sysbox-runc", "io.containerd.runc.v2", "runcvm"]` or `["*"]`
| images | allowed docker images (a wildcard may be used to allow the user to specify an arbitrary element of the image string) | mandatory | N/A | `["alpine:latest","i386/alpine:latest"]` |
| unixusers | array of the unix user account for which to run the IDE | optional | `["dockside"]` | `["john","jim"]`
| mounts | tmpfs, bind and/or volume mounts | optional | `{}` | `{ "tmpfs": [{ "dst": "/tmp","tmpfs-size": "1G"}], "volume": [{"src": "ssh-keys", "dst":"/home/mycompany/.ssh"}], "bind": [{"src": "/source/path", "dst": "/dest/path", "readonly": true}] }`
| gitURLs | allowed git repository URLs that may be cloned on launch; use `["*"]` to allow any URL | optional | `[]` | `["https://github.com/myorg/*"]` or `["*"]`
| IDEs | allowed IDE installations for the devtainer; use `["*"]` to allow all IDEs available in the Dockside image (under `/opt/dockside/ide/`); include the literal string `"none"` to also permit launching with no IDE at all (SSH-only) — see [SSH-only devtainers](extensions/ide.md) | optional | `["*"]` | `["theia/latest", "openvscode/latest", "none"]`
| ide | whether the IDE subsystem is available at all for this profile; if `false`, `IDEs` resolves to `["none"]` regardless of any real IDE patterns configured — see [SSH-only devtainers](extensions/ide.md) | optional | as specified in `config.json` | `false` |
| options | dynamic user-input fields displayed in the launch form; each entry has `name`, `label`, `type`, `default`, `placeholder`, and (for `type: "select"`/`"combo"`) `values` sub-fields; values are injected into the container as `DOCKSIDE_OPTION_<NAME>` environment variables or via `entrypoint` or `command` placeholders of form `{option.<NAME>}` | optional | `[]` | `[{"name": "branch", "label": "Branch", "type": "combo", "default": "", "values": ["main"], "placeholder": "main, or type another branch name"}]`
| [hooks](extensions/lifecycle-hooks.md) | named in-image hook scripts. Keys are either a reserved `lifecycle:<event>` name (only `lifecycle:launch`/`lifecycle:start` are implemented - auto-run once launch-time git/ssh/gh setup completes) or any custom name (lowercase, hyphens allowed) for an on-demand-only action; each value is an Object with `script` (absolute in-image path, mandatory) and, for reserved lifecycle names only, `manual` (may this hook also be run on demand via `dockside hook run`, in addition to its automatic invocation? custom hooks are always on-demand-runnable and must not set this) | optional | `{}` | `{"lifecycle:launch": {"script": "/opt/myapp/hooks/on-launch.sh", "manual": true}, "update": {"script": "/opt/myapp/hooks/on-update.sh"}}`
| runDockerInit | if true, run an init process inside the devtainer | optional | `true` | `true` |
| dockerArgs | `docker run` style flags applied to the devtainer, each as one `--flag=value` string; the accepted flags are `--memory`, `--pids-limit`, `--cpus`, `--env` and `--stop-timeout` (seconds Docker waits after a stop signal before killing the container), and a profile declaring any other entry fails to launch with a message naming it | optional | `[]` | `["--memory=2G", "--pids-limit=4000", "--stop-timeout=60"]` |
| lxcfs | whether to mount [lxcfs](extensions/lxcfs.md) | optional | as specified in `config.json` | `true` |
| security | `docker run` security options | optional | as specified in `config.json` | `{ "apparmor": "unconfined", "seccomp": "unconfined" }` |
| command | [array] command to run on devtainer launch | mandatory if image does not specify a long-running entrypoint or command | `[]` | `["/bin/sh", "-c", "[ -x \"$(which sudo)\" ] \|\| (apk update && apk add sudo;); sleep infinity"]`
| entrypoint | [array] command with which to override image entrypoint | optional | `[]` | `["/my-entrypoint.sh"]` |
| mountIDE | mount the Dockside IDE volume (disable this only for images that either (a) embed their own IDE volume, such as the Dockside image itself, or (b) do not need an IDE or any Dockside configuration) | optional | `true` | `false` |
| ssh | whether to enable ssh access | optional | as specified in `config.json` | `true` |

#### Autodetection of networks, runtimes and IDEs

Profiles using `["*"]` for `networks`, `runtimes`, or `IDEs` will present only those values actually available on the host at launch time:

- **Networks** are discovered by inspecting the Docker networks currently connected to the Dockside container.
- **Runtimes** are discovered by querying the host's Docker daemon.
- **IDEs** are discovered by scanning the `/opt/dockside/ide/` directory for installed IDE versions (e.g. `theia/latest`, `openvscode/latest`).

This means profiles using `["*"]` require no updates when new runtimes, networks, or IDEs become available (subject always to the resources the user is granted access to in `users.json` and `roles.json`).

`"none"` (no IDE / SSH-only) is never auto-discovered or implied by `["*"]` — it is not a real installed IDE, so it must be listed explicitly in a profile's `IDEs`, or forced on for every devtainer via `ide: false` (per-profile) or `ide.default: false` (globally, in `config.json`). See [SSH-only devtainers](extensions/ide.md).

#### Network name format

Docker network names may contain letters, digits, hyphens, underscores (`_`), and dots (`.`).

#### Git URL format

Values in `gitURLs`, and the `gitURL` field supplied at launch, may optionally end with `.git` (e.g. `https://github.com/org/repo.git` is equivalent to `https://github.com/org/repo`). Both HTTPS (e.g. `https://github.com/newsnowlabs/dockside.git`) and SSH (e.g. `git@github.com:newsnowlabs/dockside.git`) URLs are supported.

#### Option types

Each `options` entry's `type` is either:

- `"text"` (the default if `type` is omitted): a free-text input.
- `"select"`: a dropdown restricted to the entries listed in that option's `values` array (mandatory,
  non-empty, for this type) — a submitted value outside `values` is rejected.
- `"combo"`: like `"select"` — a dropdown menu sourced from `values` (mandatory, non-empty) — but
  editable: any typed value is accepted too, not just one of the listed entries. Good for a "common
  choices, or type your own" field; see the `branch` option in
  [`250-git-repo.json`](https://github.com/newsnowlabs/dockside/blob/main/app/server/example/config/profiles/250-git-repo.json)
  for a working example.

If `default` is set, it pre-fills the input as real, editable text the user can overwrite — it is
*not* shown as greyed-out placeholder hint text. `placeholder` is a separate, independent sub-field:
native input hint text, shown only while the field is empty (so it has no visible effect once
`default` has populated the field, unless the user clears it).

#### Launch-time git branch/PR checkout

The example [`250-git-repo.json`](https://github.com/newsnowlabs/dockside/blob/main/app/server/example/config/profiles/250-git-repo.json) profile builds on `gitURLs` clone-on-launch by adding a single `options` entry with the reserved name `ref`, which may hold a branch name, a PR number, or a full GitHub URL copied straight from the browser. This name is special-cased by `launch.sh`: once the launch-time `gitURL` has been cloned, it interprets `ref` as follows, in order:

- `https://github.com/<org>/<repo>/pull/<n>` (any trailing path/query/fragment, e.g. `/files`, `?diff=split`, ignored) — treated as PR `<n>`.
- `https://github.com/<org>/<repo>/tree/<ref>` or `.../commits/<ref>` — treated as a branch. Since a GitHub branch name may itself contain `/`, the URL is inherently ambiguous between "the whole remainder is the branch name" and "part of it is a subdirectory the URL is deep-linking into" — `launch.sh` resolves this by trying progressively shorter prefixes of the remainder against `origin`'s actual branches (via `git ls-remote`) until one matches, starting with the full remainder (which is what matches immediately for the common case: a URL with no subpath). This isn't a guess: git's ref namespace is hierarchical, so `feature` and `feature/foo` can never both exist as branches at the same time, meaning there is exactly one real branch any given remainder could resolve to, and the search finds it.
- Anything else: after stripping any leading `#` (so `42` and `#42` are equivalent), purely numeric → a PR number, running `gh pr checkout --force <ref>` (falling back to `git fetch origin refs/pull/<ref>/head && git checkout FETCH_HEAD` if `gh` is unavailable or that fails); otherwise a branch name, fetched and reset (`git reset --hard`) onto `origin`'s tip, failing loudly rather than silently creating an empty local branch if it doesn't exist there.

This checkout only happens when a repository was actually cloned, i.e. when the profile's `gitURLs` is non-empty *and* the user supplies a `gitURL` at launch — and, since `ref` is fixed for the reservation's whole lifetime and can never change after creation, only on the devtainer's genuine first start; a later restart leaves an already-checked-out ref alone. `--force`/`reset --hard` rather than a fast-forward-only merge is safe specifically because of that one-shot guarantee: a fresh devtainer has no prior local work of the user's own on the requested ref to lose, so a pre-existing local branch of that name (e.g. one baked into the image) converges unconditionally onto the just-fetched remote tip even if it had diverged, rather than failing loudly. For profiles with no `gitURLs`, or when the `gitURL` field is left blank at launch, no cloning or ref switching occurs — the `ref` field still populates `DOCKSIDE_OPTION_REF` like any other `options` entry (see the `options` row above), but that value has no special meaning unless the profile's own `command`/`entrypoint`/[hook](extensions/lifecycle-hooks.md) chooses to consume it. See [Lifecycle hooks](extensions/lifecycle-hooks.md) for the full set of patterns — including this one — for making a launched devtainer switch to (and actually run) a requested branch or PR, and how to pick between them.

> **Why doesn't `launch.sh` also switch a pre-existing repo when `gitURLs` isn't used?** It deliberately doesn't fall back to acting on a repo already present in the image (or left over from a previous launch) when there's no fresh `GIT_URL` clone to anchor it to. An application's own entrypoint could already be using that repo — mid-build, or about to start a service from it — and a checkout landing underneath it from a separate process would risk leaving the working tree in an indeterminate state. The [entrypoint and hook patterns](extensions/lifecycle-hooks.md) exist precisely so the *application* stays in control of when a switch happens, rather than something external doing it to a repo the app doesn't know is changing.

### Profile routers

A profile may specify zero or more routers. Each router consists of:

- `name`: uniquely identifies the router within the profile (any unique string will do)
- `prefixes`: an array of one or more domain name prefixes that when requested, in conjunction with a correct domain, will select the router (or, the `"*"` wildcard value may otherwise be used)
- `domains`: an array of one or more domain names that when requested, in conjunction with a correct prefix, will select the router (or, the `"*"` wildcard value should otherwise be used)
- `https` (optional): an object specifying, for incoming public https requests selecting the router, the protocol and port within the devtainer to which the request should be forwarded
- `http` (optional): an object specifying, for incoming public http requests selecting the router, the protocol and port within the devtainer to which the request should be forwarded
- `auth`: an array of permitted auth/access levels that may be set on a devtainer for this router (see [auth/access levels](#router-auth%2Faccess-levels))

### Router auth/access levels

The available router auth/access levels, from most to least restrictive, are:

- Devtainer owner only (`owner`): router may be accessed only by the devtainer owner (the user who launched the devtainer)
- Devtainer developers only (`developer`): router may be accessed only by users named as developers of the devtainer
- Devtainer developers and viewers only (`viewer`): router may be accessed only by users named as developers or viewers of the devtainer
- Dockside users (`user`): i.e. router may be accessed by any authenticated Dockside user
- Public (`public`): router may be accessed by anyone with the URL, without access-control restrictions

Planned but as-yet not-fully-implemented router auth/access levels, are:
- Devtainer cookie (`containerCookie`) i.e. a secret cookie unique to the devtainer must be presented to access this router

## Access Control Model

This section explains how the two access-control concepts work together at runtime.

### Profile `auth` array vs active access mode

The profile's `auth` array defines the **selectable range** of access modes the owner may choose for each router. It does not dictate what mode is currently active.

The **active access mode** per router is stored in `meta.access.{routerName}` on the devtainer record. It defaults to the first element of the profile's `auth` array and can be changed by the owner or a named developer via the Edit UI or CLI `--access` flag.

### Who can access a service

| Active mode | Who can access |
|---|---|
| `public` | Everyone (unauthenticated visitors and all Dockside users) |
| `user` | Any authenticated Dockside user |
| `viewer` | Devtainer owner + named developers + named viewers |
| `developer` | Devtainer owner + named developers only |
| `owner` | Devtainer owner only |

### Viewer vs Developer roles on a devtainer

A devtainer can be shared with other users by listing them in the Viewers list or Developers list.

**Named developers**:
- Can view the devtainer in the UI (or list the devtainer via the CLI)
- Can access the IDE and SSH router (subject to the router's active mode being `developer` or `owner`)
- Can access routers whose active mode is `developer` (Devtainer developers only), `viewer` (Devtainer developers and viewers only), `user` (Dockside users), or `public` (unauthenticated users)
- Can edit: description, viewers list, developers list, IDE, access modes, and network

**Named viewers**:
- Can view and list the devtainer, seeing its owner, description and viewers list, but not its developers list or launch details (image, git URL, IDE, options)
- Can access routers whose active mode is `viewer`, `user`, or `public`
- **Cannot** access the IDE or SSH router — these are always restricted to `owner`/`developer`
- **Cannot** edit any container properties (description, viewers, developers, access mode, network, IDE)

**Other users**:
- Cannot view or list the devtainer
- Can access routers whose active mode is `user`, or `public` only
- **Cannot** access anything else

**Admin users** (role with `viewAllContainers` permission, or the `admin` role):
- Can see all containers regardless of sharing
- The `admin` role is special: a user with the `admin` role is auto-granted all permissions and access to all available resources, unless explicitly denied

### Router visibility in list and get responses

When listing devtainers or fetching details of a specific devtainers, Dockside filters each devtainer's routers to only those the requesting user can access at the current access setting. For example, a viewer will see an empty routers list for a container whose routers are all set to `developer` mode.

### IDE and SSH routers

The IDE and SSH routers are always restricted to `owner` or `developer` access. They cannot be set to `viewer`, `user`, or `public` mode. Only named developers (and the owner) receive an entry in the devtainer's `~/.ssh/authorized_keys` file.

## Users

Dockside users and roles are normally managed through the **Admin UI** (`/admin/users` and `/admin/roles`, requires the `manageUsers` permission) or the `dockside user` / `dockside role` CLI (see below); `users.json` and `passwd` are the underlying store, editable directly as an advanced/offline method. An 'admin' user is the only user specified by default — it is recommended to give at least one team admin a dedicated username.

A user record specifies:

- `id`: a unique numeric id, not currently used (number)
- `email`: user's email address, used today to configure `.gitconfig` for the user and potentially in future for automated emails (string)
- `name`: user's display name, used today to configure `.gitconfig` for the user (string)
- `role`: user's role, as configured in `roles.json` (string)
- `permissions`: specific [permissions](#permissions) that should be enabled or disabled, in customisation of those conferred from the user's role (object)
- `resources`: host and Dockside [resources](#resources) to which the user should or should not have access, of the following types:
    - `profiles`: profiles the user is permitted to deploy (object or array)
    - `networks`: Docker networks the user's devtainers are permitted to join, subject also to the profile (object or array) and detected networks connected to the Dockside container; defaults to `["*"]`
    - `runtimes`: Docker runtimes the user is permitted to use using, subject also to the profile (object or array) and detected runtimes available on the Docker daemon; defaults to `["*"]`
    - `IDEs`: IDE installations the user is permitted to select (e.g. `["theia/latest"]`, `["*"]`); defaults to `["*"]` (all available IDEs) for all users (object or array)
    - `images`: Docker images the user is permitted to launch, subject also to the profile (object or array)
    - `auth`: the auth/access levels the user is permitted to specify for a devtainer's router, subject also to the devtainer's profile (object or array)
- `ssh`:
    - `publicKeys`: a map of named ssh public key strings (e.g. `{ "laptop": "ssh-rsa ..." }`) that will be automatically written to devtainers' `~/.ssh/authorized_keys` files for devtainers owned by, or shared with, the user (as 'developer'); individual keys can be added/removed via the CLI with `--set ssh.publicKeys.keyname="ssh-rsa ..."` and `--set ssh.publicKeys.keyname=`
    - `keypairs`: a map of named keypair objects — an arbitrary `{ name: { public, private } }` map (the name `*` remains a valid key name, alongside others also supported), each entry having `public` and `private` properties. **All** complete pairs are loaded into the devtainer's ssh-agent at launch; an incomplete or malformed entry is skipped, with a warning surfaced in the devtainer terminal. Add/remove via the CLI with `--set ssh.keypairs.<name>.public=...` / `--set ssh.keypairs.<name>.private=@<file>` and `--unset ssh.keypairs.<name>` (e.g. `{"*": {"public": "ssh-ed25519 AAAA... me@team", "private": "-----BEGIN OPENSSH PRIVATE KEY-----\n...\n-----END OPENSSH PRIVATE KEY-----\n"}, "github": {"public": "...", "private": "..."}}`)
- `gh_token`: an optional GitHub Personal Access Token (string); when set, the token is passed as the `GH_TOKEN` environment variable into every container launched by or shared with the user, enabling the bundled `gh` CLI to authenticate automatically (e.g. for `gh pr checkout`)

Each team member needs a user record and a password. Create them through the Admin UI or `dockside user create` (which writes both); editing `users.json` and [`passwd`](#passwords) directly is the advanced/offline alternative.

### Managing users with the CLI

Users can be created and managed using the `dockside` CLI (requires `manageUsers` permission), avoiding manual edits to `users.json` and `passwd`:

```sh
# List all users
dockside user list

# Create a user and set their password in one step
dockside user create alice --email alice@example.com --role developer --user-password s3cret

# Inspect a user record
dockside user get alice

# Add an SSH public key from file (auto-provisioned into the user's devtainers)
dockside user edit alice --set ssh.publicKeys.laptop=@~/.ssh/id_ed25519.pub

# Add a keypair for outbound SSH/git operations (e.g. git push to GitHub)
dockside user edit alice --set ssh.keypairs.*.public=@~/.ssh/id_ed25519.pub
dockside user edit alice --set ssh.keypairs.*.private=@~/.ssh/id_ed25519

# Set a GitHub Personal Access Token (enables automatic gh CLI authentication)
dockside user edit alice --gh-token github_pat_xxx

# Grant access to specific profiles
dockside user edit alice --set resources.profiles='["myprofile","ci"]'

# Remove a user
dockside user remove alice --force
```

### Permissions

Generic permissions are:

- `createContainerReservation`: permission to launch a devtainer
- `viewAllContainers`: permission to view all devtainers (except ones marked private)
- `viewAllPrivateContainers`: permission to view all devtainers including private devtainers
- `developContainers`: permission to develop devtainers that one owns or is a named developer on
- `developAllContainers`: permission to develop all devtainers irrespective of ownership or named developers
- `manageUsers`: permission to administer users and roles — the `/admin/users` and `/admin/roles` UI and the `dockside user` / `dockside role` CLI. The server enforces lock-out guards even for a holder: you cannot drop your own `manageUsers` (whether via your user record or your own role), delete your own account, or remove a role that is still in use.
- `manageProfiles`: permission to administer launch profiles — the `/admin/profiles` UI and the `dockside profile` CLI

Devtainer permissions are:

- `setContainerViewers`: permit owner or named developers to edit the list of viewers
- `setContainerDevelopers`: permit owner or named developers to edit the list of developers
- `setContainerPrivacy`: permit owner to edit the private flag
- `startContainer`: permission to start a devtainer
- `stopContainer`: permission to stop a devtainer
- `removeContainer`: permission to remove a devtainer
- `getContainerLogs`: permission to retrieve devtainer logs
- `runContainerHooks`: permission to run a devtainer's profile-declared [lifecycle hook](extensions/lifecycle-hooks.md) on demand (`dockside hook run`)

#### Permission syntax

In the `permissions` object, properties are permission names and their values are `true`/`false` (or `1`/`0`), indicating whether the permission is allowed (in the `true` or `1` case) or not allowed (in the `false` or `0` case).

> N.B. All permissions specified for a user are computed in addition to (or subtracted from) those already conferred by the user's role.

### Resources

Available resource names are:

- `profiles`: specify allowed profile filenames
- `networks`: specify allowed Docker networks
- `runtimes`: specify allowed Docker runtimes
- `IDEs`: specify allowed IDE installations (e.g. `theia/latest`, `openvscode/latest`, or `openvscode/1.109.5`), or the literal `"none"` to permit choosing no IDE (SSH-only) — treated exactly like any other IDE name, so an existing `["*"]` grant already covers `"none"` once a profile offers it; see [SSH-only devtainers](extensions/ide.md)
- `images`: specify allowed Docker images
- `auth`: specify allowed [auth/access levels](#router-auth%2Faccess-levels)

#### Resources syntax

Any resource type - `profiles`, `networks`, `images`, `runtimes`, `auth` - may be set to:

- an array of permitted resource names
- an array consisting of the wildcard value `"*"` (which indicates all names are allowed, subject to other constraints)
- an object, where properties are resource names and their values are `true`/`false` (or `1`/`0`), indicating the use of the resource is  permitted (in the `true` or `1` case) or not permitted (in the `false` or `0` case); the wildcard name `"*"` may also be given with a corresponding value indicating whether use of all other resources are permitted or denied.

> N.B. All resource names specified for a user are computed in addition to (or subtracted from) those already conferred by the user's role, and are _always_ subject to the resource constraints specified within a [profile](#profiles).

Examples:

- `"networks": { "*": 1 }` - permit use of any network
- `"networks": { "*": 1, "customnet": 0 }` - permit use of any network _except_ `customnet`
- `"networks": { "*": 0, "customnet": 1 }` - permit use of _only_ `customnet` network
- `"networks": [ "customnet" ]` - permit use of _only_ `customnet` network

### Passwords

The `passwd` file is a text file (in essentially standard Unix format) containing one row per user. It should contain a row for each registered user specified in `users.json` that is not disabled, of the form `<username>:<encrypted-password>`. Passwords may currently be added, changed, or checked, from the host (or any dockside container with access to the host docker socket) using the following command:

```sh
docker exec -it dockside password [--check] <username>
```

The CLI can also set or update a password without direct host access:

```sh
dockside user create alice --user-password s3cret    # set on creation
dockside user edit   alice --user-password newpass   # update existing user
```

### Revoking a user's access to Dockside

> **After deleting a user, or modifying `users.json`, `roles.json` or `passwd` in such a way that a user's access to a running devtainer should be revoked, it is necessary to [restart the Dockside Server](#dockside-server) to ensure any open HTTP(S) or websocket connections made by that user are closed and the user's access completely revoked.**

## Roles

The syntax for `roles.json` mirrors that for `users.json`, except top-level object properties declare arbitrarily-named roles representing useful collections of permissions and resources that may be assigned to multiple users via the user's `role` property.

N.B. The `admin` role is special: a user with the `admin` role is granted all permissions and access to all available resources, unless explicitly denied either in the `admin` role definition, or in the user's record.

### Managing roles with the CLI

```sh
# List and inspect roles
dockside role list
dockside role get developer

# Create a role that allows launching devtainers from any profile
dockside role create developer \
    --set permissions.createContainerReservation=1 \
    --set resources.profiles='["*"]'

# Update a role
dockside role edit developer --set permissions.stopContainer=1

# Remove a role
dockside role remove developer --force
```

## config.json

The `config.json` file contains global config for the Dockside instance. Not all properties are user-editable, but those which are include:

- `uidCookie`: an object specifying a unique name and salt for the Dockside authentication cookie; this must be different for every nested instance of Dockside
- `globalCookie`: for an extra layer of security for the security-conscious, you may specify a name, domain and secret value for a global cookie which must be present before any part of Dockside, including the UI will respond to a web request; use this if you are uncomfortable with either the Dockside UI login screen, or devtainer services that may be set to 'public' to be exposed publicly
- `lxcfs`:  is a fuse filesystem that allows processes running with docker containers to measure their own cpu, memory, and disk usage; refer to [LXCFS](extensions/lxcfs.md) for details of the LXCFS extension
- `docker.security`: the default `apparmor` and `seccomp` security profiles (may be overriden within Dockside profiles)
- `ssh`:
    - `default`: a boolean indicating whether devtainers launched from profiles that do not contain an `ssh` property should have ssh access enabled (default true)
- `ide`:
    - `default`: a boolean indicating whether devtainers launched from profiles that do not contain an `ide` property should have the IDE subsystem enabled (default true); see [SSH-only devtainers](extensions/ide.md)