#!/usr/bin/env bash
# Alvo Android do Recompendium: scripts/port-android.sh <nome> <rom.sfc|rom.smc>
# Mesma receita do port.sh (port publicado do jogo, versão pinada; o runner do SNESRecomp já tem host Android),
# compilada com o NDK e empacotada pela casca comum. Gera build/android-<nome>/<nome>.apk (ROM dentro: só da
# instância do dono). Jogos sem receita (recomp genérico) ainda não têm APK.
# RC_ANDROID_WORK: outro disco para o código gerado, objetos e staging.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
name="$1"; ROM="$(realpath "$2")"
out="$ROOT/build/android-$name"
aw="${RC_ANDROID_WORK:-$ROOT/games}/android-$name"
NDK="$ANDROID_HOME/ndk/27.1.12297006"

size=$(stat -c %s "$ROM")
if [ $((size % 1024)) -eq 512 ]; then sha=$(tail -c +513 "$ROM" | sha1sum | cut -c1-40)
else sha=$(sha1sum "$ROM" | cut -c1-40); fi
recipe=$(awk -F'\t' -v s="$sha" '$1==s {print $2}' "$ROOT/games.tsv")
[ -n "$recipe" ] || { echo "sem APK: o recomp genérico do SNES ainda não gera Android" >&2; exit 3; }
shell="$(bash "$ROOT/scripts/android-shell.sh")"
# shellcheck disable=SC1091
source "$ROOT/recipes/common.sh"
# shellcheck disable=SC1090
source "$ROOT/recipes/$recipe.sh"
work="$aw"   # as receitas usam $work para arquivos auxiliares

echo "== [1/4] port $recipe (${COMMIT:0:7}) e C recompilado"
src="$ROOT/games/.src/$recipe-$COMMIT"
if [ ! -d "$src/.git" ]; then
  rm -rf "$src"; mkdir -p "$src"
  git -C "$src" init -q
  git -C "$src" fetch -q --depth 1 "$REPO" "$COMMIT"
  git -C "$src" checkout -q FETCH_HEAD
  git -C "$src" submodule update -q --init --recursive --depth 1 || git -C "$src" submodule update -q --init --recursive
fi
rm -rf "$aw"; mkdir -p "$aw"
cp "$ROM" "$aw/game.sfc"; ROM="$aw/game.sfc"
cp -a "$src" "$aw/src"
cd "$aw/src"
recipe_regen > "$aw/regen.log" 2>&1 || { tail -20 "$aw/regen.log" >&2; exit 1; }
recipe_patch

echo "== [2/4] compilando para ARM64 (libmain.so)"
cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release "-DPython3_EXECUTABLE=$(command -v python3)" \
  -DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake" \
  -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-29 -DANDROID_STL=c++_shared \
  -DCMAKE_PROJECT_INCLUDE="$shell/cmake/rc-android.cmake" -DRC_ANDROID_TARGET="$EXE" \
  -DRC_SDL2_SOURCE="$shell/sdl2" -DSDL2_DIR="$shell/cmake/sdl2" \
  "${CMAKE_ARGS[@]}" > "$aw/android.log" 2>&1 || { grep -A5 'CMake Error' "$aw/android.log" >&2; exit 1; }
cmake --build build --target "$EXE" SDL2 >> "$aw/android.log" 2>&1 \
  || { grep -m5 -E 'error:|Error [0-9]' "$aw/android.log" >&2; exit 1; }

echo "== [3/4] arquivos do jogo"
st="$aw/stage"; mkdir -p "$st/jni/arm64-v8a" "$st/assets/game"
llvm="$NDK/toolchains/llvm/prebuilt/linux-x86_64"
"$llvm/bin/llvm-strip" -o "$st/jni/arm64-v8a/libmain.so" build/libmain.so
"$llvm/bin/llvm-strip" -o "$st/jni/arm64-v8a/libSDL2.so" build/rc-sdl2/libSDL2.so
cp "$llvm/sysroot/usr/lib/aarch64-linux-android/libc++_shared.so" "$st/jni/arm64-v8a/"
cp "$ROM" "$st/assets/game/game.sfc"
# STAGE_DIRS (receita): pastas que o build deixa ao lado do executável (assets, mods...)
for d in ${STAGE_DIRS:-}; do [ -d "build/$d" ] && cp -r "build/$d" "$st/assets/game/"; done

echo "== [4/4] APK"
args="--no-launcher|game.sfc"
[ -n "${WEB_ARGS:-}" ] && args="$(echo "$WEB_ARGS" | tr -d "'" | sed 's|, *|\||g; s|/game.sfc|game.sfc|')"
bash "$shell/build-apk.sh" --out "$out/$name.apk" --app-id "dev.recompendium.snes.$name" \
  --title "$(awk -F'\t' -v s="$sha" '$1==s {print $3}' "$ROOT/games.tsv" | sed -E 's/ *\(.*$//')" \
  --sdl 2 --sdl-java "$shell/sdl2/android-project/app/src/main/java" --libs "SDL2,main" \
  --jni "$st/jni" --assets "$st/assets" --args "$args" --pad snes --log "$aw/gradle.log"
cd "$ROOT"; rm -rf "$aw"   # o port com o C gerado é grande e sai de novo a cada build
echo "== pronto: $out/$name.apk"
