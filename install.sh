#!/bin/bash
set +x
set -euo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C
die() { printf '错误：%s\n' "$*" >&2; exit 1; }
usage() {
  cat <<'HELP'
Xanadu-Node v1.3.5 · Linux AMD64 / ARM64
  bash install.sh [版本] [本地目录或 HTTPS 下载目录] [参数=值 ...]
  bash install.sh server_type=vless node_id=7 webapi_url=https://panel.example.org
  bash install.sh server_type=anytls node_id=8 webapi_url=https://panel.example.org \
    webapi_key_file=/root/panel.key domain=edge.example.org email=admin@example.org

默认安装脚本配套版本。其他版本须额外提供对应架构的 sha256=校验值。
添加实例时默认隐藏输入 API Key，也可使用 webapi_key_file 指定文件。
可选 name=node-7 listen=0.0.0.0。已有实例不会被覆盖。
HELP
}

# Parse only explicit fields. Never evaluate caller-provided shell syntax.
version=v1.3.5
source_dir='' checksum='' configure=no
name='' kind='' id='' panel='' keyfile='' listen=0.0.0.0 domain='' email=''
for arg in "$@"; do
  value=${arg#*=}
  case "$arg" in
    --help|-h) usage; exit 0 ;;
    server_type=*|node_type=*) kind=$value; configure=yes ;;
    node_id=*) id=$value; configure=yes ;;
    webapi_url=*) panel=$value; configure=yes ;;
    webapi_key_file=*) keyfile=$value; configure=yes ;;
    webapi_key=*) die '请使用 webapi_key_file 或隐藏输入，避免在命令行暴露密钥' ;;
    name=*) name=$value; configure=yes ;;
    listen=*) listen=$value; configure=yes ;;
    domain=*) domain=$value; configure=yes ;;
    email=*) email=$value; configure=yes ;;
    sha256=*) checksum=$value ;;
    https://*) source_dir=$arg ;;
    *=*|-*) die '未知参数，使用 --help 查看用法' ;;
    *)
      if [[ $arg =~ ^v?[0-9]+\.[0-9]+\.[0-9]+$ ]]; then version=v${arg#v}
      elif [[ -d $arg ]]; then source_dir=$arg
      else die '请指定有效版本、本地目录或 HTTPS 下载目录'; fi ;;
  esac
done
[[ $EUID == 0 ]] || die '需要 root 权限'
[[ $(uname -s) == Linux && -d /run/systemd/system ]] && command -v systemctl >/dev/null || die '需要 Linux systemd'
case $(uname -m) in
  x86_64|amd64) arch=amd64; digest=5774e01fc1989278938e3287887d2cbfe4e9cf09d10c84ac69d1b8bb88e4207a ;;
  aarch64|arm64) arch=arm64; digest=e07973e26bf227ce527b4056dd55af24fa110b2f0f738875e8de7dcb96cb04ce ;;
  *) die '仅支持 Linux AMD64 和 ARM64' ;;
esac
if [[ $version != v1.3.5 ]]; then
  [[ no == no && $checksum =~ ^[[:xdigit:]]{64}$ ]] || die '请使用在线脚本并提供目标版本的可信 SHA256'
  digest=${checksum,,}
elif [[ -n $checksum && ${checksum,,} != "$digest" ]]; then
  die '指定的校验值与内置版本不符'
fi
pkg=xanadu-node-$version-linux-$arch
if [[ -z $source_dir ]]; then
  dir=$(dirname -- "$0")
  if [[ -f $dir/$pkg.tar.gz ]]; then source_dir=$dir
  else source_dir=https://github.com/BobCoderS9/node-release/releases/download/$version; fi
fi
os=Linux
if [[ -r /etc/os-release ]]; then
  os=$(awk -F= '/^PRETTY_NAME=/{gsub(/"/,"",$2);print $2;exit}' /etc/os-release)
fi
printf 'Xanadu-Node %s · %s · %s\n' "$version" "$os" "$arch"
tmp=$(mktemp -d)
trap 'find "$tmp" -depth -delete' EXIT
if [[ $configure == yes ]]; then
  name=${name:-node-$id}
  [[ $id =~ ^[1-9][0-9]*$ && $name =~ ^[a-zA-Z0-9][a-zA-Z0-9_-]{0,62}$ ]] || die '节点 ID 或实例名无效'
  panel=${panel%/}
  panel=${panel%/api/v1}
  [[ $panel =~ ^(https://[^/]+|http://(127\.0\.0\.1|\[::1\])(:[0-9]+)?)(/.*)?$ && $panel != *[[:space:][:cntrl:]]* && $panel != *"'"* && $panel != *[?#@]* ]] || die '请填写有效的 HTTPS 面板地址'
  [[ $listen =~ ^[0-9a-fA-F.:]+$ ]] || die '监听地址无效'
  case "$kind" in
    hysteria2) kind=hysteria ;;
    vless|shadowsocks) [[ -z $domain && -z $email ]] || die '当前协议无需证书' ;;
    anytls|trojan|hysteria|vmess) ;;
    *) die '请填写支持的 server_type' ;;
  esac
  cert=()
  if [[ -n $domain || -n $email || $kind =~ ^(anytls|trojan|hysteria)$ ]]; then
    [[ $domain =~ ^[a-z0-9.-]+$ && $email =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ ]] || die '请提供证书域名 domain 和联系邮箱 email'
    cert=("$domain" "$email")
  fi
  for path in /etc/xanadu-node/nodes.d/"$name".{yaml,yml,key} /etc/xanadu-node/removed/"$name"; do
    [[ ! -e $path && ! -L $path ]] || die '同名配置或归档已存在，未覆盖'
  done
  if [[ -n $keyfile ]]; then
    [[ -s $keyfile && -f $keyfile ]] || die '密钥文件不存在或为空'
    install -m 0600 -- "$keyfile" "$tmp/panel.key"
  else
    [[ -t 0 ]] || die '非交互安装请指定 webapi_key_file'
    read -rs -p '面板 API Key（隐藏输入）: ' key
    printf '\n'
    [[ -n $key ]] || die '密钥不能为空'
    printf '%s' "$key" >"$tmp/panel.key"
    unset key
  fi
fi

install_dependencies() {
  local need=() item
  for item in tar gzip sha256sum curl flock python3 openssl certbot; do
    if [[ $item == curl && ( no == yes || $source_dir != https://* ) ]]; then continue; fi
    if ! command -v "$item" >/dev/null; then
      case $item in
        flock) need+=(util-linux) ;;
        sha256sum) need+=(coreutils) ;;
        *) need+=("$item") ;;
      esac
    fi
  done
  [[ -s /etc/ssl/certs/ca-certificates.crt || -s /etc/pki/tls/certs/ca-bundle.crt ]] || need+=(ca-certificates)
  if (( ${#need[@]} )); then
    printf '正在安装依赖 %s\n' "${need[*]}"
    if command -v apt-get >/dev/null; then
      apt-get update </dev/null
      DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${need[@]}" </dev/null
    elif command -v dnf >/dev/null; then dnf install -y "${need[@]}" </dev/null
    elif command -v yum >/dev/null; then yum install -y "${need[@]}" </dev/null
    else die '请先安装上述依赖'; fi
  fi
  python3 -I -c 'import sys; sys.exit(sys.version_info < (3,9))' || die '需要 Python 3.9 或以上'
}

install_package() {
  printf '正在获取 %s.tar.gz\n' "$pkg"
  if [[ no == yes ]]; then
    offset=$(LC_ALL=C awk '{n+=length($0)+1} /^# PAYLOAD$/{print n;exit}' "$0")
    length=17213832
    if [[ $arch == arm64 ]]; then
      offset=$((offset+length))
      length=15363515
    fi
    dd if="$0" bs=1M iflag=skip_bytes,count_bytes skip="$offset" count="$length" status=none of="$tmp/release.tar.gz"
  elif [[ $source_dir == https://* ]]; then
    curl -q --proto '=https' --proto-redir '=https' -fsSL --retry 2 --max-time 300 -o "$tmp/release.tar.gz" "${source_dir%/}/$pkg.tar.gz" || die '下载失败，请检查版本、下载目录及网络'
  else
    cp -- "$source_dir/$pkg.tar.gz" "$tmp/release.tar.gz"
  fi
  (
    cd "$tmp"
    printf '%s  release.tar.gz\n' "$digest" | sha256sum -c - || die '安装包校验失败'
    tar --no-same-owner -xzf release.tar.gz
    bash "$pkg/install.sh" </dev/null
  )
}

current=
binary=/usr/local/bin/xanadu-node
if [[ -x $binary ]]; then
  current=$("$binary" version)
  [[ $current =~ ^Xanadu-Node\ (v[0-9]+\.[0-9]+\.[0-9]+)$ ]] || die '无法识别已安装的程序'
  current=${BASH_REMATCH[1]}
  printf '%s\n' "$current" "$version" | sort -V -C || die '目标版本较低，已停止以防降级'
fi
install_dependencies
if [[ ${current:-} == "$version" && -x /usr/local/sbin/xanadu-add && -x /usr/local/sbin/xanadu && -f /etc/systemd/system/xanadu-node@.service && ! -d /var/lib/xanadu-installer/pending ]]; then
  echo '当前版本已安装，跳过程序替换和重启。'
else
  install_package
fi
[[ $("$binary" version) == "Xanadu-Node $version" ]] || die '安装后版本核对失败'
if [[ $configure == yes ]]; then
  /usr/local/sbin/xanadu-add "$name" "$kind" "$id" "$panel" "$tmp/panel.key" "$listen" "${cert[@]}"
  systemctl is-active --quiet "xanadu-node@$name.service" || die "实例启动失败，请运行 xanadu logs $name"
  printf '实例 %s 已启动，已设置开机自启。\n' "$name"
fi
cat <<'HELP'
Xanadu-Node 管理命令
  xanadu                打开交互菜单
  xanadu list           查看实例
  xanadu add            添加节点并启动
  xanadu config NAME create=1 ...  根据面板命令创建并启动新实例
  xanadu config [NAME]  查看配置，追加 参数=值 可修改
  xanadu status NAME    查看运行状态
  xanadu logs NAME      查看运行日志
  xanadu start NAME     启动
  xanadu stop NAME      停止
  xanadu restart NAME   重启
  xanadu remove NAME    停用并归档指定实例
HELP
exit 0
# PAYLOAD
