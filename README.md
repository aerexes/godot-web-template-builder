# Godot Web template builder (build-only repository)

Compiles an **official-source** Godot 4.7.2-stable Web release template.
This repository must contain **only** these files. Never add game projects, assets, saves, keys or personal data.

## Folder structure

```
godot-web-template-builder/
├── .github/workflows/build-web-template.yml
├── scripts/build_web_template.sh
└── README.md
```

## What one run does

Runs two builds in parallel on free `ubuntu-24.04` runners, using Godot commit `ed1daf0bf` (tag `4.7.2-stable`)
and Emscripten 4.0.20:

| Variant | SCons flags |
|---|---|
| `baseline` | `platform=web target=template_release threads=no` |
| `custom` | the same + `disable_3d=yes optimize=size_extra` |

`javascript_eval` is not changed, so JavaScriptBridge stays enabled. Nothing else is removed.
Each variant uploads `web_release.zip` (a single-threaded template), `size_report.txt` (exact WASM bytes) and `build.log`.

## Create the repository (Android-friendly)

1. On github.com (use "Desktop site" if needed): **+ > New repository**, name `godot-web-template-builder`, **Public**, no template. Create it.
2. **Add file > Create new file**. In the name box type `.github/workflows/build-web-template.yml` (typing `/` makes folders). Paste the workflow text from the ZIP. Commit.
3. Repeat for `scripts/build_web_template.sh` and `README.md`.
4. Do not enable or add secrets.

## Run it

1. Open the **Actions** tab. If asked, click to enable workflows.
2. Select **Build Godot Web template > Run workflow**. Keep the defaults, press the green button.
3. Wait for both jobs. Open each job's summary for the exact WASM bytes.

## Download

Open the finished run, scroll to **Artifacts**, download `web-template-custom` (and `web-template-baseline` for comparison).
GitHub gives you a ZIP; inside it are `web_release.zip`, `size_report.txt` and `build.log`.
Keep `web_release.zip` unextracted. Artifacts are kept for 30 days.

## Pinning and verification

- **GitHub Actions** are pinned to full commit SHAs: `actions/checkout` v4.2.2 and `actions/upload-artifact` v4.6.2.
  Check them yourself with `git ls-remote https://github.com/actions/checkout.git refs/tags/v4.2.2` and
  `git ls-remote https://github.com/actions/upload-artifact.git refs/tags/v4.6.2` (the SHA in the workflow must match the output; for an annotated tag, use the line ending in `^{}`).
- **Emscripten** is pinned to exactly 4.0.20 and the run fails if `emcc` reports anything else.
  The emsdk installer itself is the current official one; its commit is written to `size_report.txt`.
- **SCons**: no exact version is documented for Godot 4.7.2 (docs only require 4.4 or newer), so the default is `>=4.4,<5`.
  The exact version used is written to `size_report.txt`. After a run that compiles and passes, you can enter it in the `scons_version` box next time.

## Duration and known failures

- Duration is **not measured yet**. Godot's own CI allows 60 minutes for a cached web build, so plan for up to about 2 hours for a first cold build. The job limit is 150 minutes.
- Fails if: the tag or commit does not match, the Emscripten install or a download fails, the runner runs out of memory or time, or `disable_3d` triggers a compile error in 4.7.2 (unverified).
- A green run proves only that it compiled. Test it with the game before relying on it.
