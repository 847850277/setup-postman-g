#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

fail() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

case "$RUNNER_OS/$RUNNER_ARCH" in
    Linux/X64) asset=postman-g-linux-x86_64.tar.gz ;;
    macOS/ARM64|macOS/X64) asset=postman-g-macos-universal.tar.gz ;;
    *) fail "Unsupported runner $RUNNER_OS/$RUNNER_ARCH. Use Linux x64, macOS arm64/x64 or Windows x64." ;;
esac

releases=https://github.com/847850277/postman-gpui/releases
fetch() {
    curl --disable --fail --silent --show-error --location --proto '=https' \
        --connect-timeout 15 --max-time 120 "$@"
}

version=$POSTMAN_G_VERSION
if [[ $version == latest ]]; then
    url=$(fetch --head --output /dev/null --write-out '%{url_effective}' "$releases/latest")
    [[ $url == "$releases/tag/"* ]] || fail 'Latest did not resolve to a postman-g release.'
    version=${url#"$releases/tag/"}
fi
[[ $version =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z][0-9A-Za-z.-]*)?$ ]] ||
    fail 'Invalid release tag. Expected latest, vX.Y.Z or vX.Y.Z-prerelease.'

work=$(mktemp -d "${RUNNER_TEMP:?}/postman-g.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
bin="$work/bin"
archive="$work/$asset"
base="$releases/download/$version"
echo "Downloading $asset from release $version..."
fetch --retry 2 --output "$archive" "$base/$asset"
fetch --retry 2 --output "$work/SHA256SUMS" "$base/SHA256SUMS"

# Accept the release's ./filename and standard text and binary checksum markers.
expected=$(awk -v asset="$asset" '
    { sub(/\r$/, "") }
    /^[ \t]*$/ { next }
    {
        if (NF != 2 || length($1) != 64 || $0 !~ /^[0-9a-fA-F]+[ \t]+[^ \t]+$/) exit 1
        name = $2
        sub(/^\*/, "", name)
        sub(/^\.\//, "", name)
        if (name == asset) {
            count++
            hash = tolower($1)
        }
    }
    END {
        if (count != 1) exit 1
        print hash
    }
' "$work/SHA256SUMS") || fail "Expected exactly one valid SHA256SUMS entry for $asset."

if command -v sha256sum >/dev/null 2>&1; then
    actual=$(sha256sum < "$archive")
elif command -v shasum >/dev/null 2>&1; then
    actual=$(shasum -a 256 < "$archive")
else
    fail 'sha256sum or shasum is required to verify postman-g.'
fi
[[ ${actual%% *} == "$expected" ]] || fail "SHA256 mismatch for $asset."
echo "Verified SHA256 for $asset."

# Only stream the root executable to a fixed path. Never unpack archive paths or links.
members=$(tar -tzf "$archive")
[[ $members == postman-g ]] || fail 'Expected only postman-g at the root of the archive.'
mkdir "$bin"
tar -xOzf "$archive" postman-g > "$bin/postman-g"
[[ -s "$bin/postman-g" ]] || fail 'Missing or empty postman-g executable.'
chmod 755 "$bin/postman-g"
rm -- "$archive" "$work/SHA256SUMS"

printf '%s\n' "$bin" >> "$GITHUB_PATH"
printf 'version=%s\npath=%s\n' "$version" "$bin/postman-g" >> "$GITHUB_OUTPUT"
trap - EXIT
echo "Installed postman-g $version at $bin/postman-g"
