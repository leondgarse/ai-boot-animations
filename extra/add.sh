#!/bin/zsh
# Add a looping video as a new boot animation, then rebuild + reinstall.
#
#   extra/add.sh <source> [key] [Title]
#
# <source> is one of:
#   - a Chrome Web Store URL or 32-letter extension id (live-wallpaper
#     extensions that bundle their video, e.g. img/bg.mp4)
#   - a local .mp4 / .webm / .mov file that already loops seamlessly
# key   : folder name under extra/ (default: first word of the store slug
#         or the file name), lower case
# Title : name in the menu (default: Key capitalised)
#
# Env: INTRO=6 (intro seconds, taken from the loop's end, fades in from
#      black so it flows straight into the loop), FADE=4.5 (when the intro
#      turns into the see-through background), NOINSTALL=1 to skip rebuild.
set -e
setopt extendedglob
HERE=${0:A:h}
SRC=${1:?usage: extra/add.sh <chrome-store-url|extension-id|video-file> [key] [Title]}
INTRO=${INTRO:-6}
FADE=${FADE:-4.5}
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

if [[ -f $SRC ]]; then
  VIDEO=${SRC:A}
  KEY=${2:-${${SRC:t:r}%%[-_ ]*}}
else
  ID=$(print -r -- $SRC | grep -oE '[a-p]{32}' | head -1)
  [[ -n $ID ]] || { echo "no extension id in: $SRC"; exit 1; }
  SLUG=$(print -r -- $SRC | sed -nE 's#.*/detail/([^/]+)/.*#\1#p')
  KEY=${2:-${SLUG%%-*}}
  echo "⬇️  downloading extension $ID …"
  curl -fsSL -o $WORK/ext.crx "https://clients2.google.com/service/update2/crx?response=redirect&prodversion=140.0&acceptformat=crx2,crx3&x=id%3D$ID%26uc"
  mkdir $WORK/ext
  (cd $WORK/ext && unzip -qo ../ext.crx 2>/dev/null) || true
  # biggest video file in the extension
  VIDS=($WORK/ext/**/*.(#i)(mp4|webm|mov)(N.OL))   # largest first
  VIDEO=${VIDS[1]}
  [[ -n $VIDEO ]] || { echo "no video inside the extension (it may stream it from the web)"; exit 1; }
fi
KEY=${KEY:l}
[[ -n $KEY && $KEY != *[^a-z0-9_-]* ]] || { echo "bad key '$KEY'; pass one: extra/add.sh <src> mykey"; exit 1; }
case $KEY in claude|gpt|antigravity|deepseek) echo "key '$KEY' is taken by a built-in"; exit 1;; esac
TITLE=${3:-${(C)KEY}}
OUT=$HERE/$KEY/assets
mkdir -p $OUT

DUR=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$VIDEO")
echo "🎞  $TITLE ← ${VIDEO:t} (${DUR}s)"
# seamless check: first vs last frame
ffmpeg -v error -y -i "$VIDEO" -frames:v 1 -vf scale=480:-2 $WORK/a.png
ffmpeg -v error -y -sseof -0.1 -i "$VIDEO" -update 1 -vf scale=480:-2 $WORK/b.png
SSIM=$(ffmpeg -i $WORK/a.png -i $WORK/b.png -lavfi ssim -f null - 2>&1 | grep -oE 'All:[0-9.]+' | cut -d: -f2)
echo "   first/last frame similarity: $SSIM (≥0.95 loops cleanly)"
(( SSIM >= 0.95 )) || echo "   ⚠️  may jump when it repeats"

V="fps=30,scale=-2:1080:flags=lanczos"
ENC=(-c:v hevc_videotoolbox -tag:v hvc1 -movflags +faststart)
ffmpeg -v error -y -i "$VIDEO" -an -vf "$V" $ENC -b:v 10M $OUT/loop.mp4
ST=$(( DUR > INTRO ? DUR - INTRO : 0 ))
if ffprobe -v error -select_streams a -show_entries stream=index -of csv=p=0 "$VIDEO" | grep -q .; then
  ffmpeg -v error -y -ss $ST -i "$VIDEO" -vf "$V,fade=in:st=0:d=1.5" \
    -af "afade=in:st=0:d=1.5" $ENC -b:v 12M -c:a aac -b:a 160k $OUT/intro.mp4
else
  ffmpeg -v error -y -ss $ST -i "$VIDEO" -f lavfi -i anullsrc=r=48000:cl=stereo -shortest \
    -map 0:v -map 1:a -vf "$V,fade=in:st=0:d=1.5" $ENC -b:v 12M -c:a aac -b:a 64k $OUT/intro.mp4
fi
print -r -- $TITLE > $OUT/title.txt
print -r -- $FADE > $OUT/fade.txt
echo "✅ extra/$KEY/assets: $(du -sh $OUT | cut -f1)"

if [[ -z $NOINSTALL ]]; then
  zsh $HERE/../mac-all-in-one/install.sh 2>&1 | grep -E 'error|打包完成|装好了' || true
  echo "▶️  preview:  ~/Applications/AIBootAnimations.app/Contents/MacOS/AIBootAnimations --preview --profile ghostty --anim $KEY"
fi
