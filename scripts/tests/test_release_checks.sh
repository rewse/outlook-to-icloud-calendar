#!/bin/bash
# Tests the release scripts without touching the login keychain or a real
# remote: signatures here are ad-hoc only, and pushes go to a local bare
# repository.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="$(mktemp -d /tmp/o2i-release-checks.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
FAILURES=0

fail() {
    echo "FAIL: $*" >&2
    FAILURES=$((FAILURES + 1))
}

# expect <exit code> <stderr substring or empty> -- <command...>
expect() {
    local want_code="$1" want_err="$2"
    shift 3
    local err code
    err="$("$@" 2>&1 >/dev/null)"
    code=$?
    if [ "$code" -ne "$want_code" ]; then
        fail "$* exited $code, want $want_code ($err)"
    elif [ -n "$want_err" ] && [[ "$err" != *"$want_err"* ]]; then
        fail "$* stderr '$err' lacks '$want_err'"
    fi
}

cat > "$WORK/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
</dict>
</plist>
PLIST

TAG="$ROOT/scripts/check_tag_version.sh"
expect 0 "" -- "$TAG" v0.1.0 "$WORK/Info.plist"
expect 1 "error: tag v0.2.0 does not match CFBundleShortVersionString 0.1.0" -- "$TAG" v0.2.0 "$WORK/Info.plist"
expect 1 "error: tag 0.1.0 does not match CFBundleShortVersionString 0.1.0" -- "$TAG" 0.1.0 "$WORK/Info.plist"

APP="$WORK/Fake.app"
mkdir -p "$APP/Contents/MacOS"
cp /usr/bin/true "$APP/Contents/MacOS/Fake"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>io.github.rewse.Outlook2iCloudCal</string>
    <key>CFBundleExecutable</key>
    <string>Fake</string>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP" 2>/dev/null || fail "ad-hoc signing the fixture failed"

SIG="$ROOT/scripts/check_signature.sh"
expect 1 "designated requirement" -- "$SIG" "$APP"
expect 1 "not found" -- "$SIG" "$WORK/Missing.app"

# A failed import must still tell the cleanup step which keychain to delete.
# `security` and `sudo` are stubs here, so no real keychain is touched.
STUBS="$WORK/stubs"
mkdir -p "$STUBS" "$WORK/runner_temp"
# shellcheck disable=SC2016 # the stubs' $1 and $@ must expand when they run
printf '#!/bin/bash\n[ "$1" = add-trusted-cert ] && exit 1\nexit 0\n' > "$STUBS/security"
# shellcheck disable=SC2016 # same as above
printf '#!/bin/bash\nexec "$@"\n' > "$STUBS/sudo"
chmod +x "$STUBS/security" "$STUBS/sudo"
: > "$WORK/github_env"
if PATH="$STUBS:$PATH" CI=true RUNNER_TEMP="$WORK/runner_temp" GITHUB_ENV="$WORK/github_env" \
    P12_PASSWORD=x "$ROOT/scripts/ci_import_signing_identity.sh" /dev/null >/dev/null 2>&1; then
    fail "ci_import_signing_identity.sh succeeded although trusting the certificate failed"
fi
grep -qx "SIGNING_KEYCHAIN=$WORK/runner_temp/signing.keychain-db" "$WORK/github_env" \
    || fail "a failed import did not export SIGNING_KEYCHAIN for cleanup"

# set_version.sh writes into a copy of the test Info.plist.
SET="$ROOT/scripts/set_version.sh"
cp "$WORK/Info.plist" "$WORK/Set.plist"
expect 2 "usage" -- "$SET"
expect 2 "usage" -- "$SET" v1.2.4 "$WORK/Set.plist" extra
for bad in 1.2.4 v1.2 v1.2.4-rc1 v1.2.010 v01.2.4; do
    expect 1 "invalid release tag" -- "$SET" "$bad" "$WORK/Set.plist"
done
"$TAG" v0.1.0 "$WORK/Set.plist" \
    || fail "set_version.sh changed Info.plist for an invalid tag"
expect 0 "" -- "$SET" v1.2.4 "$WORK/Set.plist"
expect 0 "" -- "$SET" v1.2.4 "$WORK/Set.plist"
"$TAG" v1.2.4 "$WORK/Set.plist" || fail "set_version.sh did not set 1.2.4"
[ "$(sed 's/1\.2\.4/0.1.0/' "$WORK/Set.plist")" = "$(cat "$WORK/Info.plist")" ] \
    || fail "set_version.sh changed more of Info.plist than the version"

# bump_version.sh runs in scratch clones whose origin is a local bare
# repository, so no real remote is touched.
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

# make_clone <name>: a clone at the placeholder version, pushed to its own
# bare origin, with no tags.
make_clone() {
    local repo="$WORK/$1"
    git init --quiet --bare --initial-branch=main "$repo.git"
    git init --quiet --initial-branch=main "$repo"
    mkdir -p "$repo/scripts" "$repo/Resources"
    cp "$ROOT/scripts/bump_version.sh" "$repo/scripts/"
    sed 's/0\.1\.0/0.0.0/' "$WORK/Info.plist" > "$repo/Resources/Info.plist"
    git -C "$repo" add .
    git -C "$repo" commit --quiet -m "chore: initial"
    git -C "$repo" remote add origin "$repo.git"
    git -C "$repo" push --quiet origin main
}

make_clone untagged
expect 1 "no release tag found" -- "$WORK/untagged/scripts/bump_version.sh" patch
[ -z "$(git -C "$WORK/untagged" tag --list)" ] \
    || fail "bump_version.sh tagged a repository without a release tag"

make_clone repo
REPO="$WORK/repo"
git -C "$REPO" tag v0.1.0
git -C "$REPO" push --quiet origin v0.1.0
# Leave HEAD unreleased, as after work merged since the last release.
git -C "$REPO" commit --quiet --allow-empty -m "feat: work"
git -C "$REPO" push --quiet origin main
BUMP="$REPO/scripts/bump_version.sh"
HEAD_COMMIT="$(git -C "$REPO" rev-parse HEAD)"

expect 2 "usage" -- "$BUMP" huge
expect 2 "usage" -- "$BUMP" patch --force

expect 0 "" -- "$BUMP" minor
[ "$(git -C "$REPO" rev-parse "v0.2.0^{commit}")" = "$HEAD_COMMIT" ] \
    || fail "bump_version.sh minor did not tag HEAD as v0.2.0"
[ "$(git -C "$REPO" rev-list --count HEAD)" = 2 ] \
    || fail "bump_version.sh minor created a commit"
grep -q '<string>0.0.0</string>' "$REPO/Resources/Info.plist" \
    || fail "bump_version.sh minor changed Info.plist"
[ -z "$(git -C "$REPO" ls-remote --tags origin refs/tags/v0.2.0)" ] \
    || fail "bump_version.sh minor pushed without --push"
git -C "$REPO" tag -d v0.2.0 >/dev/null

# A release tag only on origin still sets the next version, and a
# zero-padded tag does not, which bash would read as octal (v0.3.9).
git -C "$REPO" push --quiet origin HEAD~1:refs/tags/v0.3.0 \
    HEAD~1:refs/tags/v0.3.010
expect 0 "" -- "$BUMP" patch
git -C "$REPO" rev-parse --quiet --verify refs/tags/v0.3.1 >/dev/null \
    || fail "bump_version.sh patch ignored the tag v0.3.0 on origin"
[ -z "$(git -C "$REPO" tag --list v0.3.9 v0.3.11)" ] \
    || fail "bump_version.sh patch counted the zero-padded tag v0.3.010"
git -C "$REPO" tag -d v0.3.1 >/dev/null

# Other tags do not count either, and --push sends only the new tag, even
# with push.followTags and another annotated tag.
git -C "$REPO" push --quiet origin HEAD~1:refs/tags/v9.9.9-rc1 \
    HEAD~1:refs/tags/8.0.0 HEAD~1:refs/tags/v01.0.0
git -C "$REPO" tag local-only
git -C "$REPO" tag --annotate --message draft draft
git -C "$REPO" config push.followTags true
expect 0 "" -- "$BUMP" major --push
[ "$(git -C "$REPO.git" rev-parse "v1.0.0^{commit}")" = "$HEAD_COMMIT" ] \
    || fail "bump_version.sh major --push did not push v1.0.0"
[ "$(git -C "$REPO.git" rev-parse main)" = "$HEAD_COMMIT" ] \
    || fail "bump_version.sh major --push moved main on origin"
[ -z "$(git -C "$REPO" ls-remote --tags origin refs/tags/local-only refs/tags/draft)" ] \
    || fail "bump_version.sh major --push pushed another tag"

# HEAD is released now, so another tag on it is refused.
expect 1 "HEAD is already released as v1.0.0" -- "$BUMP" patch
git -C "$REPO" rev-parse --quiet --verify refs/tags/v1.0.1 >/dev/null \
    && fail "bump_version.sh tagged a released HEAD"
git -C "$REPO" commit --quiet --allow-empty -m "feat: more work"
git -C "$REPO" push --quiet origin main

# An annotated release tag on origin marks HEAD as released too.
git -C "$REPO" tag --annotate --message v1.0.5 v1.0.5
git -C "$REPO" push --quiet origin v1.0.5
git -C "$REPO" tag -d v1.0.5 >/dev/null
expect 1 "HEAD is already released as v1.0.5" -- "$BUMP" patch
git -C "$REPO" commit --quiet --allow-empty -m "feat: even more work"
git -C "$REPO" push --quiet origin main

git -C "$REPO" tag v1.0.6
expect 1 "tag v1.0.6 already exists locally" -- "$BUMP" patch
git -C "$REPO" tag -d v1.0.6 >/dev/null

git -C "$REPO" commit --quiet --allow-empty -m "chore: unpushed"
expect 1 "not in sync" -- "$BUMP" patch
git -C "$REPO" reset --quiet --keep HEAD~1

: > "$REPO/untracked"
expect 1 "uncommitted or untracked" -- "$BUMP" patch
rm "$REPO/untracked"

git -C "$REPO" switch --quiet -c feature
expect 1 "releases must be made from main" -- "$BUMP" patch
git -C "$REPO" switch --quiet main

git -C "$REPO" rev-parse --quiet --verify refs/tags/v1.0.6 >/dev/null \
    && fail "a refused bump_version.sh run left the tag v1.0.6"

# git-cliff must treat the same tags as releases as the scripts do.
CLIFF_PATTERN="$(sed -n "s/^tag_pattern = '\(.*\)'\$/\1/p" "$ROOT/cliff.toml")"
[ -n "$CLIFF_PATTERN" ] || fail "cliff.toml has no single-quoted tag_pattern"
for good in v0.0.1 v1.2.3 v10.20.30; do
    [[ "$good" =~ $CLIFF_PATTERN ]] || fail "cliff.toml tag_pattern rejects $good"
done
for bad in v1.2.010 v01.2.3 v1.2.3-rc1 1.2.3 xv1.2.3 v1.2; do
    [[ "$bad" =~ $CLIFF_PATTERN ]] && fail "cliff.toml tag_pattern accepts $bad"
done

if [ "$FAILURES" -gt 0 ]; then
    echo "$FAILURES failure(s)" >&2
    exit 1
fi
echo "PASS"
