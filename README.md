# Aimmy for macOS

An independent Apple silicon port of [Aimmy](https://github.com/Babyhamsta/Aimmy/tree/e79b0d0846e6a8f0346871a4e629574997ca7f86), built with SwiftUI, AppKit, ScreenCaptureKit, Quartz and ONNX Runtime. Requires an arm64 Mac running macOS 14 or later. The app includes a command-line runner and an unmodified AIOv10 model. Inference runs locally without Python, Windows, .NET or model conversion.

![Monitor with the bundled model and live controls](Docs/Monitor.png)

## First run

1. Open **Aimmy** from your Applications folder. For an archive install, unzip the app and move it there first. Keep the app in a stable location when granting access. This local build is ad-hoc signed and has no Developer ID notarization.
2. On **Monitor**, wait for **Ready**. Use **Test image** or drop a photo into the window. The preview shows the model's labels and confidence, including classes named by community model authors. Still images run without screen or input access.
3. **Models → Catalog** lists 95 pinned models. Click **Install**, then **Installed → Load**. You can also import your own self-contained ONNX file. Use **Refresh** to query the current upstream GitHub tree for this session. The app checks downloads against that revision's Git blob hashes. Only use models from sources you trust.
4. **Configs** imports and exports Aimmy JSON settings with the `.cfg` extension. There are 17 community configs in the pinned catalog. Suggested models are advisory. Applying a config leaves the input and recording switches unchanged. The app keeps your native preferences separately.
5. For live use, choose a display, then open **Settings** and request only the access you need. Quit and reopen if macOS asks. Start with the output switches off and enable **Show detected player** to test the overlay. Use automation only where allowed.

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
| Backslash | Cycle installed models while live with global input access |
| Delete | Stop live capture and release synthetic input |

Aim assist, auto trigger, constant tracking and frame saving start off on every launch. Pointer actions require another foreground app and a pointer on the chosen display. Constant tracking allows assist without a hold key. Auto trigger requires a hold and cannot run with constant tracking. Turn on **Require the cursor inside the target** for a second cursor check immediately before a click. A stale frame, missing permissions or an unavailable display can prevent output. A game that ignores Quartz events or uses exclusive raw input may not respond.

## Run models directly

The CLI uses the CPU by default. The app initially selects Core ML, with startup fallback to CPU. The Core ML provider can also run unsupported operators on CPU. The first load can take longer while the model compiles.

```sh
runner="$HOME/Applications/Aimmy.app/Contents/MacOS/aimmy-cli"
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
- **Performance** benchmarks synthetic frames at supported input sizes and offers a cap at 90% of measured inference throughput, up to 240 fps. The monitor measures delivered live frames separately. Preview refresh is limited to 12 fps.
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

This is a local, noncommercial port. The Windows mouse drivers, capture-hiding feature, DirectML/DirectX code and Windows self-updater are omitted. The native app uses public macOS APIs. No game-specific compatibility is implied.
