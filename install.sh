#!/bin/sh
# No installation side effects until the complete function has been parsed.
set -eu
main() {
FCX_FEED=https://raw.githubusercontent.com/H1S0K4-M0R0W/FLClashX-OpenWRT/5228d5d3dfa287dd7f0f2fca5976fc4a11dd7bc9
fail() { echo "FLClashX: $*" >&2; exit 1; }
case "$#:${1:-}" in 0:) dry=0;; 1:--dry-run) dry=1;; *) fail "usage: install.sh [--dry-run]";; esac
[ "$(id -u)" = 0 ] || fail "root required"
[ -r /etc/openwrt_release ] || fail "OpenWrt required"
. /etc/openwrt_release
case "$DISTRIB_RELEASE:$DISTRIB_TARGET" in
 24.10.5:x86/64|24.10.5:armsr/armv8) pm=opkg;;
 25.12.0:x86/64|25.12.0:armsr/armv8|25.12.5:mediatek/filogic) pm=apk;;
 *) fail "untested release/target: $DISTRIB_RELEASE $DISTRIB_TARGET";;
esac
command -v "$pm" >/dev/null || fail "$pm missing"
if [ "$pm" = opkg ]; then
 grep -Eq '^[[:space:]]*option[[:space:]]+check_signature([[:space:]]+1)?[[:space:]]*$' /etc/opkg.conf || fail "enable signed opkg feeds"
fi
space() {
 free=$(df -Pk "$1" | awk 'END {print $4}')
 [ "${free:-0}" -ge "$2" ] || fail "$1 requires $2 KiB free"
}
if [ -d /overlay ]; then space /overlay 81920; else space / 81920; fi
space /tmp 49152
ram=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)
[ "${ram:-0}" -ge 65536 ] || fail "requires 65536 KiB available RAM"
echo "$DISTRIB_RELEASE $DISTRIB_TARGET $DISTRIB_ARCH $(uname -r) $pm"
plan() {
 if [ "$pm" = opkg ]; then
  opkg --noaction install flclashx-mihomo flclashx
 else
  apk add --simulate flclashx-mihomo flclashx
 fi
}
case "$DISTRIB_TARGET:$DISTRIB_ARCH" in
 x86/64:x86_64|armsr/armv8:aarch64_generic|mediatek/filogic:aarch64_cortex-a53) ;;
 *) fail "architecture mismatch";;
esac
lock=/var/run/flclashx-install.lock
mkdir "$lock" || fail "installation locked"
newkey= newfeed= tmp=
cleanup() {
 [ -z "$newfeed" ] || rm -f "$newfeed"
 [ -z "$newkey" ] || rm -f "$newkey"
 [ -z "$tmp" ] || rm -rf "$tmp"
 rmdir "$lock"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
if [ -n "${FCX_FEED:-}" ]; then
 echo "$FCX_FEED" | grep -Eq '^https://raw[.]githubusercontent[.]com/[a-zA-Z0-9_-]+/[a-zA-Z0-9_.-]+/[0-9a-f]{40}$' || fail "invalid feed"
 tmp=$(mktemp -d /tmp/flclashx.XXXXXX)
 url=$FCX_FEED/feed/$DISTRIB_RELEASE/$DISTRIB_ARCH
 fetch() {
  (ulimit -f 512; wget -T 30 -O "$2" "$1") || fail "download failed: $1"
  [ "$(wc -c < "$2")" -le 262144 ] || fail "oversized metadata"
 }
 if [ "$pm" = opkg ]; then
  id=707f50dbaa5bd047
  hash=7c626fb896a6410f8d8d594317cfecaacd83d0b04d41ed70244625dfdf633046
  key=/etc/opkg/keys/$id
  feed=/etc/opkg/flclashx.conf
  echo "src/gz flclashx $url" > "$tmp/feed"
 else
  id=flclashx.pem
  hash=aafb2f99e817f4f8bc9001af699c0155c716fdd58bc61e290d8013d70dfe59cb
  key=/etc/apk/keys/$id
  feed=/etc/apk/repositories.d/flclashx.list
  echo "$url/packages.adb" > "$tmp/feed"
 fi
 mkdir "$tmp/keys"
 fetch "$FCX_FEED/keys/$id" "$tmp/keys/$id"
 echo "$hash  $tmp/keys/$id" | sha256sum -c - || fail "untrusted signing key"
 if [ "$pm" = opkg ]; then
  fetch "$url/Packages.gz" "$tmp/Packages.gz"
  fetch "$url/Packages.sig" "$tmp/Packages.sig"
  gzip -dc "$tmp/Packages.gz" | head -c 262145 > "$tmp/Packages"
  usign -V -m "$tmp/Packages" -p "$tmp/keys/$id" -x "$tmp/Packages.sig" || fail "bad index"
 else
  fetch "$url/packages.adb" "$tmp/packages.adb"
  apk --keys-dir "$tmp/keys" verify "$tmp/packages.adb" || fail "bad index"
 fi
 if [ "$dry" = 1 ]; then echo "Signed feed verified. Dependency resolution runs during installation."; exit 0; fi
 if [ -e "$key" ]; then
  echo "$hash  $key" | sha256sum -c - || fail "existing key mismatch"
 else
  newkey=$key
  cp "$tmp/keys/$id" "$key"
 fi
 if [ -e "$feed" ]; then
  [ "$(cat "$feed")" = "$(cat "$tmp/feed")" ] || fail "existing feed differs"
 else
  newfeed=$feed
  cp "$tmp/feed" "$feed"
 fi
elif [ "$dry" = 1 ]; then plan; exit; fi
"$pm" update
plan || fail "check signed feeds, dependencies and kernel ABI"
if [ "$pm" = opkg ]; then
 opkg install flclashx-mihomo flclashx
else
 apk add flclashx-mihomo flclashx
fi
newkey= newfeed=
/etc/init.d/flclashx enable
/etc/init.d/flclashx start
for delay in 1 2 3 4 5; do
 sleep 1
 if /etc/init.d/flclashx status >/dev/null && http_proxy= HTTP_PROXY= wget -q -T 2 -O - http://127.0.0.1:8080/api/v1/healthz | grep -q '"status":"ok"'; then
  echo "Backend online. Check /api/v1/readyz with a diagnostic token after setup."
  exit 0
 fi
done
fail "packages installed; check procd, custom listen/TLS settings and logread"
}
{ main "$@"; }
