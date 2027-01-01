# Builds libprojectM, which draws the MilkDrop presets: bash milk-library.sh SOURCE.tar.gz CMAKE NEW_FOLDER [ARCHS=arm64]
# SOURCE is libprojectM-4.1.8.tar.gz from github.com/projectM-visualizer/projectm. Everything stays in NEW_FOLDER:
#   libprojectM-4.dylib             for the app: build/libprojectM-4.dylib beside ui.sh is where ui.sh looks
#   libprojectM-4.1.8-changed.tar.gz the exact source it was made from
# A release needs that source, this script and milk-library.patch beside the app (LGPL 2.1, section 4). The licence texts are in THIRD_PARTY.md.
set -e
here="$(cd "$(dirname "$0")" && pwd)"; source=$1; cmake=$2; to=$3; archs=${4:-arm64}
[ "$(shasum -a 256 "$source" | cut -c1-64)" = f72135e8b8e5fd807f908537255b41ac7ba4830309265e830cb756535487239e ] || { echo "Not libprojectM 4.1.8."; exit 1; }
[ -n "$to" ] && [ ! -e "$to" ] || { echo "Give a folder that does not exist yet."; exit 2; }
mkdir -p "$to/source"; to="$(cd "$to" && pwd)"; tar -xzf "$source" -C "$to/source" --strip-components 1
patch -s -p1 -d "$to/source" < "$here/milk-library.patch"
rm "$to/source/vendor/SOIL2/"{stbi_pvr.h,stbi_pvr_c.h,pvr_helper.h}   # no licence, and no preset needs them
COPYFILE_DISABLE=1 tar -czf "$to/libprojectM-4.1.8-changed.tar.gz" -C "$to" --exclude .DS_Store source
"$cmake" -S "$to/source" -B "$to/build" -DCMAKE_BUILD_TYPE=MinSizeRel -DCMAKE_OSX_ARCHITECTURES="$archs" -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
  -DBUILD_SHARED_LIBS=ON -DENABLE_PLAYLIST=OFF -DENABLE_SDL_UI=OFF -DBUILD_TESTING=OFF -DCMAKE_INTERPROCEDURAL_OPTIMIZATION=ON \
  -DCMAKE_C_FLAGS="-ffile-prefix-map=$to=." -DCMAKE_CXX_FLAGS="-fvisibility-inlines-hidden -ffile-prefix-map=$to=." -DCMAKE_SHARED_LINKER_FLAGS="-Wl,-dead_strip" > "$to/build.log" 2>&1
"$cmake" --build "$to/build" --parallel 4 >> "$to/build.log" 2>&1 || { tail -30 "$to/build.log"; exit 1; }
made=$(find "$to/build" -name 'libprojectM-4*.dylib' -type f | head -1)
cp "$made" "$to/libprojectM-4.dylib"; strip -x "$to/libprojectM-4.dylib"; codesign -fs - -i libprojectM-4 "$to/libprojectM-4.dylib"
stat -f '%z bytes' "$to/libprojectM-4.dylib"; shasum -a 256 "$to/libprojectM-4.dylib"; lipo -archs "$to/libprojectM-4.dylib"; otool -L "$to/libprojectM-4.dylib" | tail -n +2
