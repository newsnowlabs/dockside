#!/usr/bin/env bash
# test.sh — Dockside automated test suite
#
# Runs static analysis and build checks that require no running container.
# Usage:
#   bash test.sh                  # run all checks
#   bash test.sh --only perl      # run one category
#   bash test.sh --only unit
#   bash test.sh --only vue
#   bash test.sh --only vuetest
#   bash test.sh --only eslint
#   bash test.sh --only stylelint
#   bash test.sh --only shellcheck
#   bash test.sh --only perltidy
#   bash test.sh --only json
#
# Exit code: 0 if all selected checks pass, 1 otherwise.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$REPO_ROOT"

# ── Colours ──────────────────────────────────────────────────────────────────
if [[ -t 1 ]]; then
  GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; RESET='\033[0m'; BOLD='\033[1m'
else
  GREEN=''; RED=''; YELLOW=''; RESET=''; BOLD=''
fi

# ── State ────────────────────────────────────────────────────────────────────
declare -A RESULTS=()
# Every check that ran or was skipped, in the order it was reached. The summary walks this rather
# than a fixed list, so a check cannot fail without also failing the run.
CHECKS=()
ONLY="${2:-}"   # set by --only flag below

# ── Argument parsing ─────────────────────────────────────────────────────────
while [[ $# -gt 0 ]]; do
  case "$1" in
    --only) ONLY="${2:-}"; shift 2 ;;
    *) echo "Unknown argument: $1"; exit 1 ;;
  esac
done

# ── Helpers ──────────────────────────────────────────────────────────────────
run_check() {
  local name="$1"; shift
  [[ -n "$ONLY" && "$ONLY" != "$name" ]] && return 0

  CHECKS+=("$name")
  echo ""
  echo -e "${BOLD}━━━ $name ━━━${RESET}"
  if "$@"; then
    RESULTS["$name"]="PASS"
    echo -e "${GREEN}✓ $name passed${RESET}"
  else
    RESULTS["$name"]="FAIL"
    echo -e "${RED}✗ $name FAILED${RESET}"
  fi
}

skip_check() {
  local name="$1"; local reason="$2"
  [[ -n "$ONLY" && "$ONLY" != "$name" ]] && return 0
  CHECKS+=("$name")
  RESULTS["$name"]="SKIP"
  echo ""
  echo -e "${YELLOW}⚠ $name skipped: $reason${RESET}"
}

# ── 1. Perl syntax / compile check ──────────────────────────────────────────
check_perl() {
  # Ensure CPAN dependencies are available (installed as Debian packages in the container)
  local missing_debs=()
  for pkg in \
              libtry-tiny-perl liburi-perl libterm-readkey-perl libjson-xs-perl libexpect-perl \
              libcrypt-rijndael-perl libmojolicious-perl \
              libyaml-libyaml-perl \
              libio-async-perl \
              ; do
    if ! dpkg -s "$pkg" &>/dev/null; then
      missing_debs+=("$pkg")
    fi
  done
  if [[ ${#missing_debs[@]} -gt 0 ]]; then
    echo "  Installing missing Perl CPAN packages via apt: ${missing_debs[*]}"
    apt-get install -y -q "${missing_debs[@]}" 2>&1 | tail -5
  fi

  local failed=0

  local modules=(
    app/server/lib/App.pm
    app/server/lib/App/ClientBuild.pm
    app/server/lib/App/Metadata.pm
    app/server/lib/App/Shutdown.pm
    app/server/lib/Containers.pm
    app/server/lib/Data.pm
    app/server/lib/EventDaemon/ContainerSync.pm
    app/server/lib/EventDaemon/LaunchDispatch.pm
    app/server/lib/EventDaemon/LaunchReadiness.pm
    app/server/lib/EventDaemon/LaunchRecovery.pm
    app/server/lib/Exception.pm
    app/server/lib/Profile.pm
    app/server/lib/Proxy.pm
    app/server/lib/Request.pm
    app/server/lib/Reservation.pm
    app/server/lib/Reservation/Launch.pm
    app/server/lib/Reservation/Load.pm
    app/server/lib/Reservation/Mutate.pm
    app/server/lib/User.pm
    app/server/lib/User/Manage.pm
    app/server/lib/Util.pm
  )

  # Note: upgrade and password-wrapper are bash scripts, also excluded.
  local scripts=(
    app/server/bin/app-server
    app/server/bin/docker-event-daemon
    app/server/bin/mkpasswd
    app/server/bin/password
    app/server/bin/json-to-yaml
  )

  for f in "${modules[@]}" "${scripts[@]}"; do
    if [[ ! -f "$f" ]]; then
      echo "  MISSING: $f"
      failed=1
      continue
    fi
    if ! perl -c -I app/server/lib -I t/stubs "$f" 2>/dev/null; then
      echo "  FAILED:  $f"
      perl -c -I app/server/lib -I t/stubs "$f" 2>&1 || true
      failed=1
    else
      echo "  OK:      $f"
    fi
  done

  return $failed
}

# ── 1b. Perl unit tests ──────────────────────────────────────────────────────
# Every t/unit/*.t stubs its own external transport and uses disposable temporary storage, so the
# suite needs no running service. Each test adds app/server/lib and t/stubs to @INC itself; the
# -I flags here keep that true for a test invoked through a different working directory. prove
# exits nonzero if any test file fails, which is what propagates a failure to the runner.
check_unit() {
  if ! command -v prove &>/dev/null; then
    echo "prove not found (part of the perl package)"
    return 1
  fi
  shopt -s nullglob
  local tests=(t/unit/*.t)
  shopt -u nullglob
  if [[ ${#tests[@]} -eq 0 ]]; then
    echo "  (no unit tests found under t/unit)"
    return 0
  fi
  prove -I app/server/lib -I t/stubs "${tests[@]}" 2>&1
}

# ── 2. Vue / JS production build ────────────────────────────────────────────
check_vue() {
  if ! command -v npm &>/dev/null; then
    echo "npm not found — skipping Vue build"
    return 1
  fi

  (
    cd app/client

    # Only run npm install if node_modules is missing or package-lock.json changed
    if [[ ! -d node_modules ]]; then
      echo "  Running npm install..."
      npm install --prefer-offline 2>&1
    else
      echo "  node_modules present, skipping npm install"
    fi

    echo "  Running npm run build..."
    npm run build 2>&1
  )
}

# ── 3. Vue unit tests (Vitest smoke suite) ───────────────────────────────────
check_vuetest() {
  if ! command -v npm &>/dev/null; then
    echo "npm not found — cannot run Vue unit tests"
    return 1
  fi
  if [[ ! -d app/client/node_modules ]]; then
    echo "node_modules not installed — run the 'vue' check first"
    return 1
  fi
  (
    cd app/client
    echo "  Running Vitest..."
    npx --no-install vitest run 2>&1
  )
}

# ── 4. ESLint ────────────────────────────────────────────────────────────────
check_eslint() {
  if ! command -v npm &>/dev/null; then
    echo "npm not found — cannot run ESLint"
    return 1
  fi
  if [[ ! -d app/client/node_modules ]]; then
    echo "node_modules not installed — run the 'vue' check first"
    return 1
  fi
  (
    cd app/client
    echo "  Running ESLint on src/..."
    npx --no-install eslint src/ --ext .js,.vue 2>&1
  )
}

# ── 5. StyleLint ─────────────────────────────────────────────────────────────
check_stylelint() {
  if ! command -v npm &>/dev/null; then
    echo "npm not found — cannot run StyleLint"
    return 1
  fi
  if [[ ! -d app/client/node_modules ]]; then
    echo "node_modules not installed — run the 'vue' check first"
    return 1
  fi
  (
    cd app/client
    echo "  Running StyleLint on src/..."
    npx --no-install stylelint "src/**/*.{vue,scss,css}" 2>&1
  )
}

# ── 6. ShellCheck ─────────────────────────────────────────────────────────────
check_shellcheck() {
  if ! command -v shellcheck &>/dev/null; then
    echo "shellcheck not found (install with: apt-get install -y shellcheck)"
    return 1
  fi

  # Note: json-to-yaml is a Perl one-liner with no shebang, so excluded from shellcheck.
  local scripts=(
    test.sh
    app/scripts/entrypoint.sh
    app/scripts/runscripts/nginx/run
    app/scripts/runscripts/dockerd/run
    app/scripts/runscripts/docker-event-daemon/run
    app/scripts/runscripts/app-server/run
    app/scripts/runscripts/bind/run
    app/scripts/runscripts/dehydrated/run
    app/scripts/runscripts/logrotate/run
    app/scripts/runscripts/playwright-proxy/run
    app/server/bin/upgrade
    app/server/bin/password-wrapper
    app/scripts/container/launch.sh
    app/scripts/hooks/dockside-self-update.sh
    app/server/example/images/multi-repo-demo/multi-repo-switch-and-serve.sh
    app/server/example/images/react-nextjs/build.sh
    app/server/example/images/react-nextjs/entrypoint.sh
    app/server/example/images/react-vite/build.sh
    app/server/example/images/react-vite/entrypoint.sh
    app/server/example/images/vue3/build.sh
    app/server/example/images/vue3/entrypoint.sh
    app/server/example/images/vue3-nuxt/build.sh
    app/server/example/images/vue3-nuxt/entrypoint.sh
    app/server/example/images/jekyll/build.sh
    app/server/example/images/jekyll/entrypoint.sh
    app/server/example/images/svelte/build.sh
    app/server/example/images/svelte/entrypoint.sh
    app/server/example/images/hugo/build.sh
    app/server/example/images/hugo/entrypoint.sh
    build/development/claude-code/statusline.sh
    t/integration/run_tests.sh
    t/integration/harness.sh
  )

  local failed=0
  for f in "${scripts[@]}"; do
    if [[ ! -f "$f" ]]; then
      echo "  MISSING: $f"
      failed=1
      continue
    fi
    if shellcheck --severity=error "$f" 2>&1; then
      echo "  OK:      $f"
    else
      echo "  FAILED:  $f"
      failed=1
    fi
  done
  return $failed
}

# ── 7. perltidy formatting check ─────────────────────────────────────────────
check_perltidy() {
  if ! command -v perltidy &>/dev/null; then
    echo "perltidy not found"
    return 1
  fi

  local profile="build/development/perltidyrc"
  if [[ ! -f "$profile" ]]; then
    echo "perltidy profile not found at $profile"
    return 1
  fi

  local failed=0
  local tmpfile
  tmpfile="$(mktemp)"

  # Avoid process substitution: /dev/fd may not exist in all container environments
  local pm_list
  pm_list="$(mktemp)"
  find app/server/lib -name '*.pm' | sort > "$pm_list"

  while IFS= read -r f; do
    perltidy --profile="$profile" -st "$f" > "$tmpfile" 2>&1
    if ! diff -q "$f" "$tmpfile" &>/dev/null; then
      echo "  FORMAT DIFF: $f"
      diff "$f" "$tmpfile" || true
      failed=1
    else
      echo "  OK:          $f"
    fi
  done < "$pm_list"

  rm -f "$tmpfile" "$pm_list"
  return $failed
}

# ── 8. JSON / YAML validation ─────────────────────────────────────────────────
check_json() {
  local failed=0

  # Note: no static t/integration/config/{users,roles}.json config files exist —
  # the integration harness creates all users/roles/profiles dynamically via the
  # admin API instead.
  local json_files=(
    app/client/package.json
    app/client/jsconfig.json
  )

  for f in "${json_files[@]}"; do
    if [[ ! -f "$f" ]]; then
      echo "  MISSING: $f"
      failed=1
      continue
    fi
    if python3 -m json.tool "$f" > /dev/null 2>&1; then
      echo "  OK (JSON): $f"
    else
      echo "  INVALID:   $f"
      python3 -m json.tool "$f" 2>&1 || true
      failed=1
    fi
  done

  # Example profiles and the example config.json are relaxed JSON with '//' comments (see e.g.
  # 900-dockside.json) - python3 -m json.tool would reject every one of them, which is exactly
  # why they were never in $json_files above and so went unchecked entirely until this loop was
  # added. Validate with the *actual* function Data.pm uses to load them at runtime -
  # Data::parse_json, which strips '//' comments with its own two regexes before calling
  # from_json($text, {relaxed=>1}) - rather than reimplementing/guessing at that logic here,
  # which would silently drift from the real parser the moment either changed.
  if perl -I app/server/lib -MData -e 1 2>/dev/null; then
    shopt -s nullglob
    local profile_files=(app/server/example/config/profiles/*.json app/server/example/config/config.json)
    shopt -u nullglob
    for f in "${profile_files[@]}"; do
      if perl -I app/server/lib -MData -e '
         local $/;
         open(my $fh, "<", $ARGV[0]) or die "open: $!";
         eval { Data::parse_json(<$fh>) } or die "$@";
      ' "$f" 2>/tmp/dockside-test-json-err; then
        echo "  OK (relaxed JSON): $f"
      else
        echo "  INVALID:   $f"
        cat /tmp/dockside-test-json-err
        failed=1
      fi
    done
    rm -f /tmp/dockside-test-json-err
  else
    echo "  (Data.pm not loadable standalone, skipping example profile validation)"
  fi

  # YAML
  if python3 -c "import yaml" 2>/dev/null; then
    for f in docker-compose.yml; do
      if [[ ! -f "$f" ]]; then continue; fi
      if python3 -c "import yaml, sys; yaml.safe_load(open('$f'))" 2>&1; then
        echo "  OK (YAML): $f"
      else
        echo "  INVALID:   $f"
        failed=1
      fi
    done
  else
    echo "  (python3-yaml not available, skipping YAML validation)"
  fi

  return $failed
}

# ── 9. Python syntax check ───────────────────────────────────────────────────
check_python() {
  local failed=0
  local py_files=()

  # Gather all Python files under t/integration/ and cli/
  while IFS= read -r -d '' f; do
    py_files+=("$f")
  done < <(find t/integration cli -name '*.py' -print0 2>/dev/null | sort -z)

  if [[ ${#py_files[@]} -eq 0 ]]; then
    echo "  (no Python files found)"
    return 0
  fi

  for f in "${py_files[@]}"; do
    if python3 -m py_compile "$f" 2>&1; then
      echo "  OK:     $f"
    else
      echo "  FAILED: $f"
      failed=1
    fi
  done
  return $failed
}

check_integration() {
  if [[ -z "${DOCKSIDE_TEST_HOST:-}" && -z "${DOCKSIDE_TEST_IMAGE:-}" && \
        "${DOCKSIDE_TEST_MODE:-}" != 'local' ]]; then
    echo "  SKIP: Set DOCKSIDE_TEST_HOST or DOCKSIDE_TEST_IMAGE to run integration tests."
    echo "  See t/integration/README.md for full usage."
    return 1
  fi
  bash "$REPO_ROOT/t/integration/run_tests.sh"
}

# ── Run checks ───────────────────────────────────────────────────────────────
echo -e "${BOLD}Dockside test suite${RESET}"
echo "Repo: $REPO_ROOT"

run_check "perl"       check_perl
run_check "unit"       check_unit
run_check "vue"        check_vue
run_check "vuetest"    check_vuetest
run_check "eslint"     check_eslint
run_check "stylelint"  check_stylelint
run_check "shellcheck" check_shellcheck
run_check "json"       check_json
run_check "python"     check_python
# perltidy is available via --only perltidy but excluded from the default run:
# many files do not currently conform to the perltidy profile.
[[ -n "$ONLY" ]] && run_check "perltidy" check_perltidy
# Integration tests require a running Dockside instance; opt-in only:
[[ -n "$ONLY" ]] && run_check "integration" check_integration

# ── Summary ──────────────────────────────────────────────────────────────────
echo ""
echo -e "${BOLD}━━━ Summary ━━━${RESET}"

overall=0
if [[ ${#CHECKS[@]} -eq 0 ]]; then
  echo -e "  ${RED}✗ no such check: ${ONLY}${RESET}"
  overall=1
fi
for name in "${CHECKS[@]}"; do
  result="${RESULTS[$name]}"
  case "$result" in
    PASS) echo -e "  ${GREEN}✓ PASS${RESET}  $name" ;;
    FAIL) echo -e "  ${RED}✗ FAIL${RESET}  $name"; overall=1 ;;
    SKIP) echo -e "  ${YELLOW}⚠ SKIP${RESET}  $name" ;;
  esac
done

echo ""
if [[ $overall -eq 0 ]]; then
  echo -e "${GREEN}All checks passed.${RESET}"
else
  echo -e "${RED}One or more checks FAILED.${RESET}"
fi

exit $overall
