#!/bin/bash
# Offline tests: the camera, ffmpeg and the screens are all stubbed.
set -uo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/stubs" "$tmp/run" "$tmp/config" "$tmp/ctrl"
export PATH="$tmp/stubs:$PATH" XDG_RUNTIME_DIR="$tmp/run" XDG_CONFIG_HOME="$tmp/config" XDG_STATE_HOME="$tmp/state" CTRL="$tmp/ctrl"
export CAMBIENT_DEVICE="$tmp/video0"
: >"$CAMBIENT_DEVICE"

cat >"$tmp/stubs/v4l2-ctl" <<'EOF'
#!/bin/bash
case $3 in
  --list-ctrls) for f in "$CTRL"/*; do echo "  ${f##*/} 0x00 (int) : value=0"; done ;;
  -C) echo "$4: $(<"$CTRL/$4")" ;;
  -c) echo "${4#*=}" >"$CTRL/${4%%=*}" ;;
esac
EOF

# The scene: pixel = LIGHT * exposure / 1000 + 1.2, with the same grey
# placeholder as the real camera when a frame would be nearly black.
cat >"$tmp/stubs/ffmpeg" <<'EOF'
#!/usr/bin/python3
import os, sys
exposure = int(open(os.environ["CTRL"] + "/exposure_time_absolute").read())
gain = int(open(os.environ["CTRL"] + "/gain").read())
open(os.environ["CTRL"] + "/../captures", "a").write(f"{exposure}/{gain}\n")
mean = float(os.environ.get("LIGHT", "8.4")) * exposure * (8 if gain == 100 else 1) / 1000 + 1.2
n = 64 * 36
if mean >= 255:
    frame = bytes([255]) * n
elif mean < 4.5:
    frame = bytes([41]) * n
else:
    low = int(min(mean, 255))
    frame = bytes(min(low + (i % 5) - 2, 255) for i in range(n))
sys.stdout.buffer.write(frame * 16)
touch = os.environ.get("TOUCH")  # name:percent, a user change during the reading
if touch:
    name, percent = touch.split(":")
    open(os.environ["CTRL"] + "/../screen-" + name, "w").write(percent + "\n")
EOF

cat >"$tmp/stubs/hyprctl" <<'EOF'
#!/bin/bash
[[ -n ${HYPR_JSON:-} ]] && { echo "$HYPR_JSON"; exit; }
echo '[{"name":"eDP-1","make":"Chimei Innolux Corporation","model":"N140HCA-EAC","description":"Panel","disabled":false},{"name":"DP-1","make":"LG Electronics","model":"LG HDR 4K","description":"LG","disabled":false}]'
EOF

cat >"$tmp/stubs/omarchy-brightness-display" <<'EOF'
#!/bin/bash
[[ $1 == --no-osd ]] && shift
if (( $# == 3 )); then echo "${3%\%}" >"$CTRL/../screen-$2"; else cat "$CTRL/../screen-$2"; fi
EOF
chmod +x "$tmp"/stubs/*

reset_camera() {
  local c
  for c in auto_exposure:3 exposure_time_absolute:156 gain:0 exposure_dynamic_framerate:1 \
    backlight_compensation:1 gamma:100 privacy:0; do
    echo "${c#*:}" >"$CTRL/${c%:*}"
  done
  : >"$tmp/captures"
}
camera() { cat "$CTRL"/{auto_exposure,exposure_time_absolute,gain,exposure_dynamic_framerate,backlight_compensation,gamma} | xargs; }

failed=0
check() { # check <name> <expected> <actual>
  if [[ $2 == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; failed=1; fi
}
meter() { "$root/bin/cambient-lightmeter" | jq -r "$1"; }
tool() { "$root/bin/cambient-brightness" "$1" | jq -r "$2"; }
screens() { cat "$tmp/screen-eDP-1" "$tmp/screen-DP-1" | xargs; }

reset_camera
check "evening reads ok" ok "$(LIGHT=8.4 meter .status)"
check "evening needs one capture" "625/100" "$(xargs <"$tmp/captures")"
check "camera settings restored" "3 156 0 1 1 100" "$(camera)"
reset_camera
check "bright level is close" true "$(LIGHT=108 meter '.level > 100 and .level < 115')"
check "bright steps down once" "625/100 625/0" "$(xargs <"$tmp/captures")"
reset_camera
check "daylight steps shorter" true "$(LIGHT=900 meter '.level > 850 and .level < 950')"
reset_camera
check "a fully white frame is not 'cannot see'" true "$(LIGHT=2000 meter '.status == "ok" and .level > 1800')"
reset_camera
check "dark cannot see" cant-see "$(LIGHT=0 meter .status)"
check "dark gives up after one capture" "625/100" "$(xargs <"$tmp/captures")"
check "dark restores settings" "3 156 0 1 1 100" "$(camera)"
reset_camera
echo 1 >"$CTRL/privacy"
check "privacy control cannot see" cant-see "$(meter .status)"
check "privacy takes no capture" "" "$(xargs <"$tmp/captures")"

reset_camera
exec {held}<"$CAMBIENT_DEVICE"
# The descriptor is inherited by the meter itself, so hold it from a child too.
sleep 30 <&$held & holder=$!
exec {held}<&-
check "camera in use is busy" busy "$(meter .status)"
check "busy leaves settings alone" "3 156 0 1 1 100" "$(camera)"
kill "$holder"; wait "$holder" 2>/dev/null

echo 22 >"$tmp/screen-eDP-1"; echo 42 >"$tmp/screen-DP-1"
check "remember saves" remembered "$(LIGHT=8.4 tool remember .result)"
last() { jq -r "$1" "$tmp/state/cambient-brightness/last.json"; }
check "the reading is recorded for the bar" true "$(last '.status == "ok" and .level > 8 and .at > 0')"
echo 90 >"$tmp/screen-eDP-1"; echo 90 >"$tmp/screen-DP-1"
check "adjust applies" adjusted "$(LIGHT=8.4 tool adjust .result)"
check "remembered levels come back per screen" "22 42" "$(screens)"
LIGHT=108 tool adjust .result >/dev/null
read -r laptop lg < <(screens)
check "brighter room means brighter screens" true "$( ((laptop > 22 && lg > 42)) && echo true)"
echo 70 >"$tmp/screen-eDP-1"; echo 80 >"$tmp/screen-DP-1"
LIGHT=108 tool remember .result >/dev/null
LIGHT=8.4 tool adjust .result >/dev/null
check "first point survives a second" "22 42" "$(screens)"
LIGHT=108 tool adjust .result >/dev/null
read -r laptop lg < <(screens)
check "second point is reproduced" true "$( ((laptop >= 69 && laptop <= 71 && lg >= 79 && lg <= 81)) && echo true)"
echo 70 >"$tmp/screen-eDP-1"; echo 80 >"$tmp/screen-DP-1"

check "a dark room only reports" cant-see "$(LIGHT=0 tool adjust .result)"
check "and changes nothing" "70 80" "$(screens)"
check "cannot-see is recorded too" cant-see "$(last .status)"
check "pressing again does not confirm" cant-see "$(LIGHT=0 tool adjust .result)"
check "the dark button applies" adjusted "$(tool dark .result)"
check "default dark level" "10 10" "$(screens)"
echo 3 >"$tmp/screen-eDP-1"; echo 5 >"$tmp/screen-DP-1"
before=$(cat "$tmp/config/cambient-brightness/points.json")
check "remember in the dark asks first" true "$(LIGHT=0 tool remember '.result == "cant-see" and .remember')"
check "and saves nothing" "$before" "$(cat "$tmp/config/cambient-brightness/points.json")"
check "the save-dark button saves" true "$(tool remember-dark .dark)"
tool dark .result >/dev/null
check "dark level is reproduced" "3 5" "$(screens)"

points="$tmp/config/cambient-brightness/points.json"
saved() { jq -c "$1" "$points"; }
check "points sit on checkpoints" '[8,128]' "$(saved '[.monitors.Panel.points[][0]]')"
check "the built-in panel is flagged, not named" "true" "$(tool curve '.screens[0].builtIn')"
check "an external screen is called by model" "LG HDR 4K" "$(tool curve '.screens[1].label')"
shown() { HYPR_JSON="$1" tool curve '[.screens[].label] | join("|")'; }
check "a code-only model falls back to the make" "LG Electronics" \
  "$(shown '[{"name":"DP-1","make":"LG Electronics","model":"0x000764AA","description":"x","disabled":false}]')"
check "no model or make falls back to the connector" "DP-1" \
  "$(shown '[{"name":"DP-1","make":"","model":"","description":"x","disabled":false}]')"
check "identical monitors are told apart" "LG HDR 4K (DP-1)|LG HDR 4K (DP-2)" \
  "$(shown '[{"name":"DP-1","model":"LG HDR 4K","description":"a","disabled":false},{"name":"DP-2","model":"LG HDR 4K","description":"b","disabled":false}]')"
check "results carry the label too" "Panel LG HDR 4K" "$(LIGHT=8.4 tool adjust '[.screens[] | (.label | if . == "" then "Panel" else . end)] | join(" ")')"
check "curve lists both screens" "eDP-1 DP-1" "$(tool curve '[.screens[].name] | join(" ")')"
check "curve marks remembered checkpoints" '[3,7]' "$(tool curve '.screens[0].remembered' | jq -c .)"
check "curve never falls" true "$(tool curve '[.screens[].curve | . == sort] | all')"

check "reset reports" reset "$(tool reset .result)"
check "reset forgets everything" '{}' "$(saved .monitors)"
check "reset keeps a backup" '[8,128]' "$(jq -c '[.monitors.Panel.points[][0]]' "$points.bak")"
tool reset .result >/dev/null
check "a second reset keeps the backup" true "$(jq '.monitors | length == 2' "$points.bak")"
check "after reset the curve is built in" true "$(tool curve '.builtin as $b | [.screens[].curve == $b] | all')"

echo 25 >"$tmp/screen-eDP-1"; echo 25 >"$tmp/screen-DP-1"
LIGHT=16.3 tool remember .result >/dev/null
check "a point snaps to the nearest checkpoint" '[16,24.8]' "$(saved '.monitors.Panel.points[0]')"
LIGHT=16.3 tool adjust .result >/dev/null
check "snapping keeps the chosen level" "25 25" "$(screens)"
check "a correction fades out" '[15,15,8,0,0]' "$(tool curve '.builtin as $b | .screens[0].curve as $c | [4,5,6,7,10] | map($b[.] - $c[.])' | jq -c .)"

echo '{"version":1,"monitors":{"Panel":{"points":[[16.29,25]],"dark":4}}}' >"$points"
check "old memory is converted" '[16]' "$(tool curve '.screens[0].remembered | map([1,2,4,8,16,32,64,128,256,512,1024][.])' | jq -c .)"
tool dark .result >/dev/null
check "old dark level survives" 4 "$(cat "$tmp/screen-eDP-1")"

echo '{"version":2,"monitors":{"Panel":{"points":[[2,60],[4,60],[512,62]]}}}' >"$points"
echo '{"version":2,"monitors":{"Panel":{"points":[[20,50],[3,10]]}}}' >"$points"
check "off-grid points are snapped" '[4,16]' "$(tool curve '.screens[0].remembered | map([1,2,4,8,16,32,64,128,256,512,1024][.])' | jq -c .)"
check "curve says which screens remember" "true false" "$(tool curve '[.screens[].hasMemory] | map(tostring) | join(" ")')"

echo '{"version":2,"monitors":{"Panel":{"points":[[2,60],[4,60],[512,62]]}}}' >"$points"
check "awkward points still never fall" true "$(tool curve '.screens[0].curve | . == sort')"

one() { "$root/bin/cambient-brightness" "$1" "$2" | jq -r "$3"; }
tool reset .result >/dev/null
echo 33 >"$tmp/screen-eDP-1"; echo 66 >"$tmp/screen-DP-1"
check "levels reports each screen" '{"eDP-1":33,"DP-1":66}' "$(tool levels .levels | jq -c .)"
check "remember one screen" "DP-1" "$(LIGHT=8.4 one remember DP-1 '[.screens[].name] | join(" ")')"
check "only that screen is saved" '["LG"]' "$(saved '.monitors | keys')"
LIGHT=8.4 tool remember .result >/dev/null
check "reset one screen" DP-1 "$(one reset DP-1 .screen)"
check "the other screen is kept" '["Panel"]' "$(saved '.monitors | keys')"
check "one-screen reset backs up first" true "$(jq '.monitors | has("LG")' "$points.bak")"
before=$(saved .)
check "unknown monitor cannot be reset" error "$(one reset HDMI-9 .result)"
check "unknown monitor cannot be remembered" error "$(LIGHT=8.4 one remember HDMI-9 .result)"
check "and nothing changes" "$before" "$(saved .)"
tool reset .result >/dev/null
echo 50 >"$tmp/screen-eDP-1"; echo 50 >"$tmp/screen-DP-1"
check "a screen changed during the reading is kept" '["DP-1"]' "$(LIGHT=8.4 TOUCH=DP-1:77 tool adjust '[.kept[].name]' | jq -c .)"
check "the other screen is still adjusted" "31 77" "$(screens)"
rm "$tmp/screen-DP-1"
check "an uncontrollable screen is null" null "$(tool levels '.levels["DP-1"]')"

exit "$failed"
