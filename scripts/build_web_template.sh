#!/usr/bin/env bash
# Builds ONE Godot Web release template from the official Godot source.
# Usage: bash scripts/build_web_template.sh <baseline|custom>
#
# baseline: platform=web target=template_release threads=no
# custom:   the same + disable_3d=yes optimize=size_extra
#
# javascript_eval is deliberately NOT passed: JavaScriptBridge stays enabled.
# This script never touches any game project; it only uses public sources.
#
# Godot 4.8 toolchain: Emscripten 6.0.12 (official build containers and the Godot docs), Python 3.10+,
# SCons 4.x, and the "zstandard" Python package (the docs require it on Python 3.10 to 3.13).
set -euo pipefail

VARIANT="${1:?usage: build_web_template.sh <baseline|custom>}"
GODOT_TAG="${GODOT_TAG:-4.8-stable}"
# The full 40-character commit the tag must resolve to. No default on purpose: it has to be supplied and is matched exactly.
EXPECTED_COMMIT="${EXPECTED_COMMIT:?EXPECTED_COMMIT (the full 40-character Godot commit SHA of the tag) is required}"
EM_VERSION="${EM_VERSION:-6.0.12}"
EMSDK_COMMIT="${EMSDK_COMMIT:-}"          # blank = emsdk tag EM_VERSION; or a full 40-character emsdk commit to pin exactly
SCONS_VERSION="${SCONS_VERSION:-4.11.1}"  # always an exact version (4.11.1 compiled and passed the 4.7.2 build)
ZSTANDARD_VERSION="${ZSTANDARD_VERSION:-}" # blank = latest; the version used is recorded in size_report.txt

SHA40='^[0-9a-f]{40}$'
VERSION_RE='^[0-9]+(\.[0-9]+)*$'
[[ "$EXPECTED_COMMIT" =~ $SHA40 ]] || { echo "ERROR: EXPECTED_COMMIT must be a full 40-character lowercase hex SHA, got '$EXPECTED_COMMIT'" >&2; exit 1; }
if [ -n "$EMSDK_COMMIT" ]; then
  [[ "$EMSDK_COMMIT" =~ $SHA40 ]] || { echo "ERROR: EMSDK_COMMIT must be a full 40-character lowercase hex SHA, got '$EMSDK_COMMIT'" >&2; exit 1; }
fi
[[ "$EM_VERSION" =~ $VERSION_RE ]] || { echo "ERROR: bad emscripten_version '$EM_VERSION'" >&2; exit 1; }
[[ "$SCONS_VERSION" =~ $VERSION_RE ]] || { echo "ERROR: bad scons_version '$SCONS_VERSION'" >&2; exit 1; }
if [ -n "$ZSTANDARD_VERSION" ]; then
  [[ "$ZSTANDARD_VERSION" =~ $VERSION_RE ]] || { echo "ERROR: bad zstandard_version '$ZSTANDARD_VERSION'" >&2; exit 1; }
fi

ROOT="$PWD"
WORK="$ROOT/work"
OUT="$ROOT/out/$VARIANT"
mkdir -p "$WORK" "$OUT"

COMMON_FLAGS=(platform=web target=template_release threads=no)
case "$VARIANT" in
  baseline) VARIANT_FLAGS=() ;;
  custom)   VARIANT_FLAGS=(disable_3d=yes optimize=size_extra) ;;
  *) echo "Unknown variant: $VARIANT" >&2; exit 2 ;;
esac

echo "::group::1. Godot source"
git clone --depth 1 --branch "$GODOT_TAG" https://github.com/godotengine/godot.git "$WORK/godot"
GODOT_COMMIT="$(git -C "$WORK/godot" rev-parse HEAD)"
echo "Tag $GODOT_TAG -> commit $GODOT_COMMIT"
if [ "$GODOT_COMMIT" != "$EXPECTED_COMMIT" ]; then
  echo "ERROR: commit $GODOT_COMMIT is not the expected commit $EXPECTED_COMMIT" >&2
  exit 1
fi
echo "Commit matches the expected commit exactly"
echo "::endgroup::"

echo "::group::2. Emscripten $EM_VERSION"
if [ -n "$EMSDK_COMMIT" ]; then
  git init -q "$WORK/emsdk"
  git -C "$WORK/emsdk" remote add origin https://github.com/emscripten-core/emsdk.git
  git -C "$WORK/emsdk" fetch --depth 1 origin "$EMSDK_COMMIT"
  git -C "$WORK/emsdk" checkout -q FETCH_HEAD
  EMSDK_SOURCE="pinned by commit"
else
  git clone --depth 1 --branch "$EM_VERSION" https://github.com/emscripten-core/emsdk.git "$WORK/emsdk"
  EMSDK_SOURCE="from emsdk tag $EM_VERSION; to pin by commit set emsdk_commit to this SHA"
fi
EMSDK_COMMIT_USED="$(git -C "$WORK/emsdk" rev-parse HEAD)"
echo "emsdk installer commit: $EMSDK_COMMIT_USED ($EMSDK_SOURCE; recorded in size_report.txt)"
if [ -n "$EMSDK_COMMIT" ] && [ "$EMSDK_COMMIT_USED" != "$EMSDK_COMMIT" ]; then
  echo "ERROR: emsdk is at $EMSDK_COMMIT_USED, expected $EMSDK_COMMIT" >&2; exit 1
fi
( cd "$WORK/emsdk" && ./emsdk install "$EM_VERSION" && ./emsdk activate "$EM_VERSION" )
set +u
# shellcheck disable=SC1091
source "$WORK/emsdk/emsdk_env.sh"
set -u
EMCC_VERSION="$(emcc --version | head -n 1)"
echo "$EMCC_VERSION"
case "$EMCC_VERSION" in
  *"$EM_VERSION"*) ;;
  *) echo "ERROR: emcc is not version $EM_VERSION" >&2; exit 1 ;;
esac
echo "::endgroup::"

echo "::group::3. Python, SCons and zstandard"
python3 -m venv "$WORK/venv"
"$WORK/venv/bin/python" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)' \
  || { echo "ERROR: Godot 4.8 needs Python 3.10+, found $("$WORK/venv/bin/python" --version)" >&2; exit 1; }
SCONS_SPEC="scons==$SCONS_VERSION"
"$WORK/venv/bin/pip" install --quiet "$SCONS_SPEC"
SCONS_USED="$("$WORK/venv/bin/pip" show scons | awk '/^Version:/{print $2}')"
[ -n "$SCONS_USED" ] || SCONS_USED="unknown (see build.log)"
# zstandard is required by the Godot 4.8 build on Python 3.10 to 3.13 (harmless on 3.14+, which has zstd built in).
if [ -n "$ZSTANDARD_VERSION" ]; then ZSTD_SPEC="zstandard==$ZSTANDARD_VERSION"; else ZSTD_SPEC="zstandard"; fi
"$WORK/venv/bin/pip" install --quiet "$ZSTD_SPEC"
"$WORK/venv/bin/python" -c 'import zstandard' || { echo "ERROR: the zstandard package could not be imported" >&2; exit 1; }
ZSTD_USED="$("$WORK/venv/bin/pip" show zstandard | awk '/^Version:/{print $2}')"
[ -n "$ZSTD_USED" ] || ZSTD_USED="unknown (see build.log)"
PYTHON_USED="$("$WORK/venv/bin/python" --version)"
echo "SCons spec: $SCONS_SPEC -> installed $SCONS_USED ($PYTHON_USED)"
echo "zstandard spec: $ZSTD_SPEC -> installed $ZSTD_USED"
"$WORK/venv/bin/scons" --version | head -n 3
echo "::endgroup::"

echo "::group::3b. Check that this Godot version still knows the build options"
# Godot warns about (and may ignore) an option it does not recognise, which would silently give a much bigger template.
# So read the option list this exact source tree prints and require every option this variant passes.
cd "$WORK/godot"
HELP_TEXT="$("$WORK/venv/bin/scons" --help platform=web target=template_release 2>&1 || true)"
printf '%s\n' "$HELP_TEXT" > "$OUT/scons_help.txt"
if [ -z "${HELP_TEXT//[[:space:]]/}" ]; then
  echo "WARNING: 'scons --help' printed nothing, so the options could not be pre-checked (the size check below still applies)"
else
  REQUIRED_OPTIONS=(threads)
  [ "$VARIANT" = "custom" ] && REQUIRED_OPTIONS+=(disable_3d optimize)
  for opt in "${REQUIRED_OPTIONS[@]}"; do
    grep -q -- "$opt" <<<"$HELP_TEXT" || { echo "ERROR: this Godot version does not list the build option '$opt' (see scons_help.txt)" >&2; exit 1; }
    echo "option known: $opt"
  done
  if [ "$VARIANT" = "custom" ]; then
    grep -q -- "size_extra" <<<"$HELP_TEXT" || { echo "ERROR: optimize=size_extra is not listed by this Godot version (see scons_help.txt)" >&2; exit 1; }
    echo "value known: optimize=size_extra"
  fi
  echo "javascript_eval as listed (it is not passed, so it keeps its default):"
  grep -- "javascript_eval" <<<"$HELP_TEXT" | head -n 3 || true
fi
echo "::endgroup::"

echo "::group::4. Compile (${COMMON_FLAGS[*]} ${VARIANT_FLAGS[*]:-})"
cd "$WORK/godot"
"$WORK/venv/bin/scons" "${COMMON_FLAGS[@]}" ${VARIANT_FLAGS[@]+"${VARIANT_FLAGS[@]}"} -j"$(nproc)" \
  2>&1 | tee "$OUT/build.log"
echo "::endgroup::"

echo "::group::5. Package and measure"
shopt -s nullglob
zips=(bin/godot.web.template_release.wasm32*.zip)
if [ "${#zips[@]}" -ne 1 ]; then
  echo "ERROR: expected exactly one template zip in bin/, found ${#zips[@]}:" >&2
  ls -la bin >&2 || true
  exit 1
fi
cp "${zips[0]}" "$OUT/web_release.zip"   # nothreads template; use via custom_template/release

TMP="$(mktemp -d)"
unzip -q "$OUT/web_release.zip" -d "$TMP"
wasms=("$TMP"/*.wasm)
if [ "${#wasms[@]}" -ne 1 ]; then
  echo "ERROR: expected one .wasm inside the template zip" >&2; ls -la "$TMP" >&2; exit 1
fi
WASM_BYTES="$(stat -c %s "${wasms[0]}")"
ZIP_BYTES="$(stat -c %s "$OUT/web_release.zip")"
ZIP_SHA="$(sha256sum "$OUT/web_release.zip" | cut -d' ' -f1)"
WASM_MIB="$(awk -v b="$WASM_BYTES" 'BEGIN{printf "%.3f", b/1048576}')"
LIMIT30=31457280; LIMIT28=29360128
S30="NOT below 30 MiB"; [ "$WASM_BYTES" -lt "$LIMIT30" ] && S30="below 30 MiB"
S28="NOT below 28 MiB"; [ "$WASM_BYTES" -lt "$LIMIT28" ] && S28="below 28 MiB"

REPORT="$OUT/size_report.txt"
{
  echo "Variant:            $VARIANT"
  echo "Godot tag/commit:   $GODOT_TAG / $GODOT_COMMIT (matches the expected commit exactly)"
  echo "Emscripten:         $EMCC_VERSION (pinned: $EM_VERSION; emsdk installer commit $EMSDK_COMMIT_USED, $EMSDK_SOURCE)"
  echo "SCons:              $SCONS_USED via '$SCONS_SPEC'; $PYTHON_USED"
  echo "zstandard:          $ZSTD_USED via '$ZSTD_SPEC'"
  echo "SCons flags:        ${COMMON_FLAGS[*]} ${VARIANT_FLAGS[*]:-} (javascript_eval not disabled)"
  echo "Template zip:       web_release.zip  ($ZIP_BYTES bytes)"
  echo "Template zip SHA256 $ZIP_SHA"
  echo "WASM file in zip:   $(basename "${wasms[0]}")"
  echo "WASM bytes:         $WASM_BYTES  (= $WASM_MIB MiB; decimal $(awk -v b="$WASM_BYTES" 'BEGIN{printf "%.3f", b/1000000}') MB)"
  echo "Limit check:        $S30; $S28   (30 MiB = $LIMIT30 bytes, 28 MiB = $LIMIT28 bytes)"
  echo "Compile only. Not tested against any game: run the game tests and a browser launch before trusting it."
} | tee "$REPORT"

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  { echo "### Variant: $VARIANT"; echo '```'; cat "$REPORT"; echo '```'; } >> "$GITHUB_STEP_SUMMARY"
fi
echo "::endgroup::"
