#!/bin/bash
set -euo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
[[ $EUID == 0 && $(uname -s) == Linux && -d /run/systemd/system ]] || { echo '需要 Linux systemd 和 root 权限' >&2; exit 1; }
case $(uname -m) in
  x86_64) arch=amd64; digest=eccde0371caf16e747ab640f6b56d78868449034e7d092f782f6236dec765cda ;;
  aarch64|arm64) arch=arm64; digest=e5d1217344e55565a840485e5b651c5a738576356d83c0a84038c4fe92aa3f0d ;;
  *) echo '仅支持 Linux AMD64 和 ARM64' >&2; exit 1 ;;
esac
pkg=xanadu-node-v1.3.2-linux-$arch
tmp=$(mktemp -d)
trap 'find "$tmp" -depth -delete' EXIT
src=${1:-$(cd "$(dirname "$0")" && pwd)}
if [[ no == yes ]]; then
  offset=$(LC_ALL=C awk '{n+=length($0)+1} /^# PAYLOAD$/{print n;exit}' "$0")
  length=17206746
  if [[ $arch == arm64 ]]; then
    offset=$((offset+length))
    length=15359113
  fi
  dd if="$0" bs=1M iflag=skip_bytes,count_bytes skip="$offset" count="$length" status=none of="$tmp/release.tar.gz"
elif [[ $src == https://* ]]; then
  curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 --max-time 300 -o "$tmp/release.tar.gz" "${src%/}/$pkg.tar.gz"
else
  cp -- "$src/$pkg.tar.gz" "$tmp/release.tar.gz"
fi
cd "$tmp"
printf '%s  release.tar.gz\n' "$digest" | sha256sum -c -
tar --no-same-owner -xzf release.tar.gz
bash "$pkg/install.sh"
exit 0
# PAYLOAD
