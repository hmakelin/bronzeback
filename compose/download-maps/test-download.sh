#!/bin/bash
set -euo pipefail

script_dir=$(cd -- "$(dirname -- "$0")" && pwd)
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
mkdir -p "$root/bin" "$root/data"
sed "s|^root=/var/lib/bronzeback$|root=$root/data|" "$script_dir/download-maps" >"$root/download-maps"
cat >"$root/bin/gdown" <<'EOF'
#!/bin/bash
set -euo pipefail
printf 'download\n' >>"$TEST_DOWNLOAD_LOG"
[[ ${FAIL_DOWNLOAD:-0} != 1 ]] || exit 1
[[ $# == 6 && $1 == --folder && $2 == --retries && $3 == 3 && $4 == --output ]]
[[ $6 == https://drive.google.com/drive/folders/1l_FBE2f5VPE_PMERi8tATkP2K4n-CzBu ]]
cp -a "$TEST_FOLDER" "$5"
EOF
chmod +x "$root/bin/gdown"
mkdir -p "$root/folder/nested"
printf 'imagery\n' >"$root/folder/nested/image.JP2"
export PATH="$root/bin:$PATH" TEST_FOLDER="$root/folder" TEST_DOWNLOAD_LOG="$root/downloads"
bash "$root/download-maps"
cmp "$root/folder/nested/image.JP2" "$root/data/incoming/orthoimagery/nested/image.JP2"
inode=$(stat -c %i "$root/data/incoming")
FAIL_DOWNLOAD=1 bash "$root/download-maps"
[[ $(stat -c %i "$root/data/incoming") == "$inode" ]]
[[ $(wc -l <"$TEST_DOWNLOAD_LOG") == 1 ]]
bash "$root/download-maps" --refresh
[[ $(stat -c %i "$root/data/incoming") == "$inode" ]]
if FAIL_DOWNLOAD=1 bash "$root/download-maps" --refresh; then
    printf 'Failed Drive download unexpectedly succeeded\n' >&2
    exit 1
fi
rm "$root/folder/nested/image.JP2"
if bash "$root/download-maps" --refresh; then
    printf 'Empty Drive folder unexpectedly accepted\n' >&2
    exit 1
fi
[[ -f $root/data/incoming/orthoimagery/nested/image.JP2 ]]
printf 'updated imagery\n' >"$root/folder/new.jp2"
bash "$root/download-maps" --refresh
[[ ! -e $root/data/incoming/orthoimagery/nested/image.JP2 ]]
cmp "$root/folder/new.jp2" "$root/data/incoming/orthoimagery/new.jp2"
if bash "$root/download-maps" --unknown; then
    printf 'Unknown option unexpectedly accepted\n' >&2
    exit 1
fi
rm "$root/data/incoming/orthoimagery/new.jp2"
touch "$root/data/incoming/orthoimagery/empty.jp2"
bash "$root/download-maps"
cmp "$root/folder/new.jp2" "$root/data/incoming/orthoimagery/new.jp2"
printf 'PASS: cached maps, refresh, replacement, and failure preservation\n'