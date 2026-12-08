#!/usr/bin/env bash
# Builds ONE Godot Web release template from the official Godot source.
# Usage: bash scripts/build_web_template.sh <baseline|custom>
#
# baseline: platform=web target=template_release threads=no
# custom:   the same + disable_3d=yes optimize=size_extra
#
# javascript_eval is deliberately NOT passed: JavaScriptBridge stays enabled.
# This script never touches any game project; it only uses public sources.
set -euo pipefail

VARIANT="${1:?usage: build_web_template.sh <baseline|custom>}"
GODOT_TAG="${GODOT_TAG:-4.7.2-stable}"
EXPECTED_COMMIT="${EXPECTED_COMMIT:-ed1daf0bf}"
EM_VERSION="${EM_VERSION:-4.0.20}"
SCONS_VERSION="${SCONS_VERSION:-}"   # blank = range below; set an exact version to pin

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
case "$GODOT_COMMIT" in
  "$EXPECTED_COMMIT"*) echo "Commit matches expected prefix $EXPECTED_COMMIT" ;;
  *) echo "ERROR: commit $GODOT_COMMIT does not start with $EXPECTED_COMMIT" >&2; exit 1 ;;
esac
echo "::endgroup::"

echo "::group::2. Emscripten $EM_VERSION"
git clone --depth 1 https://github.com/emscripten-core/emsdk.git "$WORK/emsdk"
EMSDK_COMMIT="$(git -C "$WORK/emsdk" rev-parse HEAD)"
echo "emsdk installer commit: $EMSDK_COMMIT (recorded in size_report.txt)"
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

echo "::group::3. SCons"
python3 -m venv "$WORK/venv"
if [ -n "$SCONS_VERSION" ]; then
  [[ "$SCONS_VERSION" =~ ^[0-9]+(\.[0-9]+)*$ ]] || { echo "ERROR: bad scons_version '$SCONS_VERSION'" >&2; exit 1; }
  SCONS_SPEC="scons==$SCONS_VERSION"
else
  SCONS_SPEC="scons>=4.4,<5"   # Godot 4.7 docs require SCons 4.4+; no exact version is documented
fi
"$WORK/venv/bin/pip" install --quiet "$SCONS_SPEC"
SCONS_USED="$("$WORK/venv/bin/pip" show scons | awk '/^Version:/{print $2}')"
[ -n "$SCONS_USED" ] || SCONS_USED="unknown (see build.log)"
PYTHON_USED="$("$WORK/venv/bin/python" --version)"
echo "SCons spec: $SCONS_SPEC -> installed $SCONS_USED ($PYTHON_USED)"
"$WORK/venv/bin/scons" --version | head -n 3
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
  echo "Godot tag/commit:   $GODOT_TAG / $GODOT_COMMIT"
  echo "Emscripten:         $EMCC_VERSION (pinned: $EM_VERSION; emsdk installer commit $EMSDK_COMMIT)"
  echo "SCons:              $SCONS_USED via '$SCONS_SPEC'; $PYTHON_USED"
  echo "To pin SCons next run: set scons_version=$SCONS_USED (only if this run compiled and passed)"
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
