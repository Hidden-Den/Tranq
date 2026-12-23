#!/usr/bin/env bash
# Собирает transcribe-cli для замера распознавания, scripts/eval-asr.py.
#
#   scripts/build-transcribe-cli.sh
#
# Готовой сборки в релизах transcribe.cpp нет. Версия берётся из Packages/TranscribeCppBinary,
# поэтому замер идёт на том же движке, что и приложение. После её обновления поменяйте
# здесь коммит тега: git ls-remote <репозиторий> 'refs/tags/vX.Y.Z^{}'.
# Приложению этот файл не нужен, поэтому он лежит в build/tools, а не в бандле.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPO="https://github.com/handy-computer/transcribe.cpp"
COMMIT="fcdf11ce393741db1bf7a84c9d3b6d74c6684866"
OUT="$ROOT/build/tools"

die() { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }

command -v cmake >/dev/null || die "нужен cmake: brew install cmake"
TAG="$(sed -nE 's#.*/releases/download/(v[^/]+)/TranscribeCpp.*#\1#p' "$ROOT/Packages/TranscribeCppBinary/Package.swift")"
[[ -n "$TAG" ]] || die "версия transcribe.cpp не найдена в Packages/TranscribeCppBinary/Package.swift"

if [[ -x "$OUT/transcribe-cli" && "$(cat "$OUT/transcribe-cli.version" 2>/dev/null)" == "$TAG $COMMIT" ]]; then
  echo "transcribe-cli $TAG уже собран: $OUT/transcribe-cli"
  exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
git -c advice.detachedHead=false clone -q --depth 1 --branch "$TAG" "$REPO" "$WORK/src"
actual="$(git -C "$WORK/src" rev-parse HEAD)"
[[ "$actual" == "$COMMIT" ]] || die "тег $TAG указывает на $actual, ожидался $COMMIT"
# Подмодули только после сверки: чужой коммит мог бы указать на чужие адреса
git -C "$WORK/src" submodule -q update --init --recursive --depth 1

cmake -S "$WORK/src" -B "$WORK/build" -DCMAKE_BUILD_TYPE=Release -DTRANSCRIBE_BUILD_TESTS=OFF >/dev/null
cmake --build "$WORK/build" --target transcribe-cli -j "$(sysctl -n hw.ncpu)" >"$WORK/build.log" 2>&1 \
  || { tail -30 "$WORK/build.log" >&2; die "сборка не удалась"; }

built="$(find "$WORK/build" -name transcribe-cli -type f -perm -u+x | head -1)"
[[ -n "$built" ]] || die "transcribe-cli не найден после сборки"
mkdir -p "$OUT"
cp "$built" "$OUT/transcribe-cli"
echo "$TAG $COMMIT" > "$OUT/transcribe-cli.version"
echo "transcribe-cli $TAG: $OUT/transcribe-cli"
