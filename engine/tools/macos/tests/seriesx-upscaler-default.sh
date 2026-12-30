#!/bin/sh
# The Series X profile and a 16:10 output take WinMac's upscaler path by default; Series S at 16:9 is left alone.
# Captures the launcher defaults without running Wine.
set -eu
cd "$(dirname "$0")/../../.."
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
cp tools/macos/play-main-mac.sh "$dir/"
cat > "$dir/silvex.sh" <<'STUB'
#!/bin/sh
echo "${SVX_UPSCALER-unset}"
STUB
chmod +x "$dir/silvex.sh"
launch() {
    console=$1; shift
    env -i PATH="$PATH" SVX_GPU=metal RAYS=0 "$@" sh "$dir/play-main-mac.sh" test.exe --console "$console"
}
test "$(launch series-s)" = unset
test "$(launch series-s SVX_OUTPUT=1920x1080)" = unset
test "$(launch series-s SVX_OUTPUT=1728x1080)" = metalfx
test "$(launch series-x)" = metalfx
test "$(launch series-x SVX_OUTPUT=2560x1440)" = metalfx
test "$(launch series-x SVX_UPSCALER=own)" = own
test "$(launch series-x SVX_FIDELITYFX_METALFX=0)" = unset
echo "seriesx-upscaler-default: ok"
