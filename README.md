# Aimmy for macOS

**[Download Aimmy 0.2.1 for Apple silicon](https://github.com/4firas/aimmac/releases/download/v0.2.1/Aimmy-macOS-arm64.zip)** · [Release notes](https://github.com/4firas/aimmac/releases/tag/v0.2.1) · [SHA-256](https://github.com/4firas/aimmac/releases/download/v0.2.1/Aimmy-macOS-arm64.zip.sha256)

An independent Mac port of [Aimmy](https://github.com/Babyhamsta/Aimmy/tree/e79b0d0846e6a8f0346871a4e629574997ca7f86). Works on Apple silicon Macs running macOS 14 or later. The app includes the AIOv10 model and runs it locally. No coding, Xcode or model conversion needed.

## Install

1. Quit any old copy of Aimmy with **Command-Q**. Download the ZIP above and double-click it in Finder.
2. Move **Aimmy.app** into Applications. If updating, replace the copy you use. Your models and configs live separately.
3. Open Aimmy. The app is ad-hoc signed and hasn't been notarized by Apple. If macOS says it can’t verify the developer, see [Apple’s instructions](https://support.apple.com/en-us/102445). Only approve software you trust. If the file is flagged as damaged or malicious, stop.

<details>
<summary>Optional one-line install or update in Terminal</summary>

The [installer](scripts/install.sh) downloads the prebuilt app, compares its checksum with the release asset, checks the bundle signature and installs it in your home Applications folder. It backs up a replaced copy as a ZIP in that folder. It does not ask for an administrator password or open the app.

```sh
installer=$(/usr/bin/curl -qfsSL --proto '=https' https://raw.githubusercontent.com/4firas/aimmac/v0.2.1/scripts/install.sh) && /bin/bash -c "$installer"
```

After installation, open Finder, press **Shift-Command-G**, enter `~/Applications` and open **Aimmy**. If you previously installed a separate copy in the system Applications folder, make sure you launch the new one.

</details>

### If permissions still show as missing after an update

1. Open **Aimmy → Settings** in the sidebar. Check that it says **Running Aimmy 0.2.1**. Click **Show this copy**. If you launched from Downloads, quit with Command-Q and open the copy in Applications.
2. Click **Request access** for each permission marked **Needed**. macOS requires you to approve access. If a prompt doesn't appear, use **Open settings** next to that permission.
3. If the switch is already on for an old copy, remove only the old Aimmy entry with the minus button where available. Add the app shown in Finder with the plus button, and enable it. Quit and reopen that same copy, then click **Check again**.
4. Click **Test screen**. A successful check reports the size of one frame from your selected display. The frame is discarded. This checks screen access independently of the model, keyboard and pointer. Enable **Aim assist** again after restarting if you use it.

[Apple’s screen recording guide](https://support.apple.com/guide/mac-help/control-access-to-screen-and-system-audio-recording-mchld6aa7d23/mac) · [Apple’s Accessibility guide](https://support.apple.com/guide/mac-help/allow-accessibility-apps-to-access-your-mac-mh43185/mac)

## Quick start on an M1 Air

1. On **Monitor**, choose **Core ML** and turn on **Air mode**. Fresh installs on a base M1 start with Air mode on. Existing settings are kept on upgrade.
2. Check **Active model**. To change it, go to **Models → Catalog → Install & use**. Wait for **Loaded**, then check the filename in Monitor. To test a screenshot without screen access, click **Test image**.
3. Leave **Live preview** off. For detection alone, enable **Show detected player**. For hold-to-assist, enable **Aim assist** instead. Keep **Auto trigger** off while tuning.
4. Go to **Settings** and request the access you need below. Reopen Aimmy if macOS asks. If you restart, turn **Aim assist** back on. Then select your display and click **Start live**.
5. Switch to the app you’re using. With assist on, hold **Right mouse** or **Left Option** to run detection. Release both to pause it. **Stop** ends capture. Only use automation where allowed.

![Air mode on Monitor, with Core ML selected and the preview off](Docs/Monitor.png)

### If it still feels slow

**Live preview** draws a copy of the screen inside Aimmy. Live detection needs screen capture, even with the preview off. In Air mode with hold-based assist, preview off, and no recording or constant tracking, the model and player boxes pause between holds. The capture stream stays open. Detection-only use runs continuously.

Air mode starts at 30 fps, filters out lower-confidence boxes, narrows the aim area and turns off random jitter, prediction, automatic clicks, capture saving and the model-switch shortcut. Switching it on starts with the Air preset and clears the previous config suggestion. Turning it off restores your earlier tuning. Applying a config can change tuning values, including jitter. In Air mode the frame limit stays at or below 30.

If your other app still stutters, stop capture and try **Performance → Live FPS limit → 20**. Run **Performance → Run benchmark** for a suggested limit on your Mac. Fixed-size models set their own input size. If movement jumps, check the model first, then check **Movement → Jitter** is zero.

![A simulated live session paused between holds](Docs/Waiting.png)

## Models and configs

The built-in catalog lists 95 models and 17 configs. **Refresh** fetches the current GitHub catalog for the session. Installed files are checked against their selected Git revision. Only load models you trust.

**Configs → Install & apply** imports a community config. If it suggests a different model, you can load the suggested one or deliberately keep the current one. If you see **Suggested model unavailable**, the named model isn’t in the current catalog or installed locally. Click **Keep current model** to apply the config with your loaded model, or choose an alternative from the same window. Aimmy remembers the choice across restarts while the pair stays active. An alternative can give different results. A failed load keeps the last working model. You can also drop an ONNX file or Aimmy `.cfg` into the window.

![Choosing a model when the suggested file is missing](Docs/ModelChoice.png)

## Live access and controls

| macOS access | Used for |
| --- | --- |
| Screen Recording | Live capture on the selected display. The app excludes its own windows. Cursor-follow mode crops a full display frame in memory. |
| Input Monitoring | Global hold keys, dynamic field of view, model switch and emergency stop. Detection alone can run without this. |
| Accessibility | Optional pointer movement and clicks. These also require Input Monitoring. |

**Stop** is available in the window and menu bar. With Input Monitoring, **Delete** stops the session globally by default. **Command-period** works while Aimmy is focused. Closing the main window stops capture. Quit with **Command-Q**. Edit assignments under **Keybinds** while stopped.

| Default binding | Action |
| --- | --- |
| Right mouse or left Option | Hold to engage enabled aim assist or auto trigger |
| Left mouse | Hold for the dynamic field of view when enabled |
| Backslash | Cycle installed models when model switching is enabled |
| Delete | Stop live capture and release synthetic input |

Aim assist, auto trigger, constant tracking and frame saving start off on every launch. Pointer actions require another foreground app and a pointer on the chosen display. Constant tracking allows assist without a hold key. Auto trigger requires a hold and cannot run with constant tracking. Turn on **Require the cursor inside the target** for a second cursor check immediately before a click. A stale frame, missing permissions or an unavailable display can prevent output. A game that ignores Quartz events or uses exclusive raw input may not respond.

## Run models directly

The CLI uses the CPU by default. The app initially selects Core ML, with startup fallback to CPU. The Core ML provider can also run unsupported operators on CPU. The first load can take longer while the model compiles.

```sh
runner="$HOME/Applications/Aimmy.app/Contents/MacOS/aimmy-cli"
[ -x "$runner" ] || runner="/Applications/Aimmy.app/Contents/MacOS/aimmy-cli"
"$runner" inspect
"$runner" detect photo.jpg --backend coreml --confidence 0.45 --out detections.png
"$runner" detect frame.png --model /path/to/model.onnx --class 0 --iou 0.55
"$runner" benchmark --backend coreml --frames 120
```

Results are JSON on standard output. Errors go to standard error. Choose a new PNG filename for each export. Image coordinates use a top-left origin in the oriented image after any reduction to a maximum edge of 8192 pixels. The runner preserves aspect ratio and removes model padding from the reported boxes. Set `--size 320` for a dynamic model. A fixed model chooses its own dimensions.

The runtime handles FP16 and FP32 RGB tensors, one NCHW image input, and a single detection tensor in either YOLOv8 layout. It recognises the older raw YOLOX grid found in the tested 416-pixel model. Live capture requires square inputs. Segmentation, pose, external tensor files, arbitrary ONNX graphs and end-to-end postprocessed output formats are outside the supported set.

## Tuning and files

- **Targeting** controls confidence, class, sticky aim, suppression, center or cursor capture, and the dynamic field of view. The third-person mask blacks out the lower-left quarter before live inference.
- **Movement** includes four movement paths, smoothing, jitter, offsets and three prediction methods. **Overlay** adjusts the ring, box, confidence and tracer.
- **Performance** benchmarks synthetic frames at supported input sizes and uses the slower frames to suggest a limit in Air mode. Standard mode offers 90% of throughput, up to 240 fps. The monitor measures delivered live frames separately. Preview refresh is limited to 12 fps.
- **Settings → Training data** can save a JPEG of the captured area up to twice per second and optionally a matching YOLO label file. Frames may contain private content. Constant tracking requires labels when saving. These files persist until you remove them.
- Local files live under `~/Library/Application Support/AimmyMac/` in `models`, `configs`, `images` and `labels`. The bundled AIOv10 stays in the app. Network access is used for explicit catalog refreshes and downloads.

## Build and test

From this directory, with Apple's Swift toolchain and macOS SDK installed, run the following commands. The first script downloads the official arm64 ONNX Runtime 1.32.0 archive and checks its SHA-256. Dependencies stay inside the ignored `Vendor` directory.

```sh
scripts/runtime.sh
swift test
scripts/build.sh "$HOME/Applications/Aimmy-local.app"
```

Use an unused destination ending in `.app`. The script packages and signs the app, verifies it and runs the bundled CLI. Without a destination the build lands in `.build/Aimmy.app`. Synced folders may attach Finder metadata to an app bundle, so use a local Applications folder for the final install.

To exercise the GitHub catalog, include a test image and render all screens offscreen, run the optional integration checks below. Use a photo known to produce detections with AIOv10. The reference run used [Ultralytics' bus image](https://github.com/ultralytics/ultralytics/blob/main/ultralytics/assets/bus.jpg).

```sh
AIMMY_NETWORK_TEST=1 AIMMY_TEST_IMAGE=/path/to/bus.jpg \
  AIMMY_RENDER_DIR="$PWD/.build/screens" swift test
```

[Verification and boundaries](Docs/Verification.md) · [C# parity check](Tests/Parity/README.md) · [Upstream licence](LICENSE) · [Model and runtime notices](Resources/NOTICES.txt)

This is a noncommercial port. The Windows mouse drivers, capture-hiding feature, DirectML/DirectX code and Windows self-updater are omitted. The native app uses public macOS APIs. No game-specific compatibility is implied.
