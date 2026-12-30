#!/bin/bash
# Run the actual launcher with a stub device and capture its exported defaults.
set -eu
cd "$(dirname "$0")/../../.."
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
mkdir -p "$root/tools/macos" "$root/target/metal"
cp tools/macos/repro-native.sh "$root/tools/macos/"
cat > "$root/target/metal/gpu-family" <<'END'
#!/bin/sh
echo "$FAMILY"
END
chmod +x "$root/target/metal/gpu-family"
cat > "$root/tools/macos/play-main-mac.sh" <<'END'
test "${SVX_METAL_DIRECT_INDIRECT_COMPUTE:-_}" = "${EXPECT_INDIRECT:-_}" || exit 1
echo "${SVX_OUTPUT:-_} ${SVX_UPSCALER_MODE:-_} ${SVX_METAL_RETINA:-_}"
END
launch() {
    env -i PATH="$PATH" "$@" bash "$root/tools/macos/repro-native.sh" test.exe
}
for f in 1007 1008; do
    indirect=_
    if [ "$f" = 1008 ]; then indirect=4; fi
    test "$(launch FAMILY=$f)" = '_ _ _'
    test "$(launch FAMILY=$f EXPECT_INDIRECT=$indirect SVX_APPLE78=1)" = '1280x720 _ 0'
    test "$(launch FAMILY=$f EXPECT_INDIRECT=2 SVX_METAL_DIRECT_INDIRECT_COMPUTE=2 SVX_APPLE78=1)" = '1280x720 _ 0'
    test "$(launch FAMILY=$f EXPECT_INDIRECT=1 SVX_METAL_DIRECT_INDIRECT_COMPUTE=1 SVX_APPLE78=1 SVX_OUTPUT=1664x936 SVX_UPSCALER_MODE=quality SVX_METAL_RETINA=1)" = '1664x936 quality 1'
done
for f in 0 1006 1009 1010 1011; do
    test "$(launch FAMILY=$f SVX_APPLE78=1)" = '_ _ _'
done
test "$(launch FAMILY=1008 SVX_APPLE78=1 SVX_GPU=other)" = '_ _ _'
