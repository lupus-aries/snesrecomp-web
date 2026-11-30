#!/usr/bin/env bash
# Alvo Linux do Recompendium: scripts/port-linux.sh <nome> <rom.sfc|rom.smc>
# Mesma receita do port.sh (port publicado do jogo, versão pinada), compilada nativa para x86_64.
# Gera build/linux-<nome>/<nome>.tar.gz (ROM dentro: só da instância do dono). Jogos sem receita ainda não têm.
# RC_LINUX_WORK: outro disco para o código gerado e objetos.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
name="$1"; ROM="$(realpath "$2")"
out="$ROOT/build/linux-$name"
aw="${RC_LINUX_WORK:-$ROOT/games}/linux-$name"

size=$(stat -c %s "$ROM")
if [ $((size % 1024)) -eq 512 ]; then sha=$(tail -c +513 "$ROM" | sha1sum | cut -c1-40)
else sha=$(sha1sum "$ROM" | cut -c1-40); fi
recipe=$(awk -F'\t' -v s="$sha" '$1==s {print $2}' "$ROOT/games.tsv")
[ -n "$recipe" ] || { echo "sem pacote Linux: o recomp genérico do SNES ainda não gera nativo" >&2; exit 3; }
# shellcheck disable=SC1091
source "$ROOT/recipes/common.sh"
# shellcheck disable=SC1090
source "$ROOT/recipes/$recipe.sh"
work="$aw"   # as receitas usam $work para arquivos auxiliares

echo "== [1/3] port $recipe (${COMMIT:0:7}) e C recompilado"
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

echo "== [2/3] compilando para x86_64"
cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release "-DPython3_EXECUTABLE=$(command -v python3)" \
  "${CMAKE_ARGS[@]}" > "$aw/linux.log" 2>&1 || { grep -A5 'CMake Error' "$aw/linux.log" >&2; exit 1; }
cmake --build build --target "$EXE" >> "$aw/linux.log" 2>&1 \
  || { grep -m5 -E 'error:|Error [0-9]' "$aw/linux.log" >&2; exit 1; }

echo "== [3/3] pacote"
rm -rf "$out"; mkdir -p "$out/$name"
strip -o "$out/$name/$EXE" "build/$EXE"
cp "$ROM" "$out/$name/game.sfc"
# STAGE_DIRS (receita): pastas que o build deixa ao lado do executável (assets, mods...)
for d in ${STAGE_DIRS:-}; do [ -d "build/$d" ] && cp -r "build/$d" "$out/$name/"; done
args="--no-launcher game.sfc"
[ -n "${WEB_ARGS:-}" ] && args="$(echo "$WEB_ARGS" | tr -d "'" | sed 's|, *| |g; s|/game.sfc|game.sfc|')"
printf '#!/bin/sh\ncd "$(dirname "$0")" && exec ./%s %s "$@"\n' "$EXE" "$args" > "$out/$name/$name"
chmod +x "$out/$name/$name"
tar -C "$out" -czf "$out/$name.tar.gz" "$name"
cd "$ROOT"; rm -rf "$aw" "$out/$name"   # o port com o C gerado é grande e sai de novo a cada build
echo "== pronto: $out/$name.tar.gz"
