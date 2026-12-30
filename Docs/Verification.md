# Release verification

## 0.2.1 · 30 December 2026

- 58 Swift tests passed on an M5 Max. The suite checked the original 17 config files and their Git blob hashes. Ten suggestions matched directly, three resolved through filename aliases and four referenced names absent from the pinned catalog. Alternatives require an explicit choice.
- The tests cover remembering a confirmed pairing after relaunch, switching Air mode on and off, handling a missing model, late key state, first-frame delivery, display selection changes and rejected callbacks from an old test. The permission panel and model chooser were rendered offscreen.
- The release ZIP passed 16 installer cases using a simulated download and isolated homes, including upgrades from 0.1.0 and 0.2.0, backup verification, rollback and duplicate-copy detection.
- Permission state and input were simulated. No privacy settings were changed and no personal display was captured. A real M1 Air, a live game, macOS approval prompts and the end-to-end screen test on a granted device remain unverified. The build is ad-hoc signed and has no Apple notarization.

## 0.2.0 · 30 December 2026

Tested on an Apple M5 Max running macOS 27.3, Swift 6.4.4 and ONNX Runtime 1.32.0. This release has **no M1 hardware or live game benchmark**. The Air mode limit controls how often Aimmy requests frames. It cannot guarantee a frame rate.

- 50 XCTest cases passed with the GitHub catalog check and offscreen UI renders enabled. Tests included a simulated fresh M1 install, a preference upgrade, hold transitions, stale frames, model load failure, config selection and a real ONNX graph that resizes after explicit model confirmation.
- A synthetic 300 px input error with jitter off produced a 31 px correction followed by a 106 px correction after a 100 ms stall in 0.1.0. In 0.2.0 the second correction was 31 px at the standard uncapped setting and at a 30 fps limit. The [comparison with the original code](../Tests/Parity/README.md) still matched 2,200 deterministic samples at 50 Hz with less than 0.00001 px difference per axis.
- Hold-only tests verified that idle samples stop before detection, queued samples from the prior hold cannot appear on a new hold, and a fresh frame can resume processing. Tests used synthetic buffers and posted no system input.
- The actual 0.2.0 ZIP passed 13 local installer cases using isolated home folders and simulated GitHub downloads. These covered first install, reinstall, upgrading 0.1.0, an open executable simulating a running app, rollback, checksums, signatures, versions and archive layout. The app is ad-hoc signed. This verifies local integrity, without a verified Developer ID or Apple notarization.
- On this test machine, 120 synthetic passes of bundled AIOv10 with the packaged CLI measured 2.02 ms median on Core ML and 13.83 ms on CPU. Those figures exclude real screen capture, display, input and the foreground application.

To check your own Mac, open **Performance → Run benchmark**. For a low-load session, enable **Air mode**, leave **Live preview** off and use the [quick start](../README.md#quick-start-on-an-m1-air).

## 0.1.0 · Original port

Local build 0.1.0 on 17 December 2026. Apple silicon M5 Max, macOS 27.3, Apple Swift 6.4.4, ONNX Runtime 1.32.0. The upstream source and catalog are pinned to [e79b0d08](https://github.com/Babyhamsta/Aimmy/tree/e79b0d0846e6a8f0346871a4e629574997ca7f86).

### Tested

- 38 Swift XCTest cases passed with the real GitHub catalog check and reference image enabled. The run covered model lifecycle, rejected input and malformed configs, simulated capture, training file writes, input state, overlay geometry and cancellation. The UI test rendered all ten pages offscreen and the image preview. The minimum window size and catalog were also inspected.
- All 17 pinned Windows configs imported and round-tripped. The [direct math comparison](../Tests/Parity/README.md) exercised 2,200 deterministic C# and Swift results. Target selections, lock states and integer pointer deltas matched. Prediction points and pre-rounding movement differed by less than 0.00001 pixels per axis.
- A clean local extract of the archive and the installation both passed deep, strict ad-hoc signature verification. The installed app launched in the background. The CLI also ran from outside the checkout. Repacking produced byte-identical GUI and CLI executables.
- The packaged CLI loaded and ran the five models below on CPU and Core ML. The last column counts returned boxes on the same 810 × 1080 test photo at 45% confidence. The image contains pedestrians by a bus. Counts indicate a completed inference, not model accuracy or game compatibility.

| Upstream filename | Input | Output tensor | Boxes on CPU / Core ML |
| --- | ---: | --- | ---: |
| AIOv10.onnx | 640 | 1 × 5 × 8400 | 2 / 2 |
| Apex Legends by Josh-atx04.onnx | 416 | 1 × 3549 × 6 | 2 / 2 |
| Big Paintball by TheAbis.onnx | 992 | 1 × 5 × 20181 | 0 / 0 |
| CounterBlox (Terrorists Role Only) by hogthewog.onnx | 640 | 1 × 6 × 8400 | 1 / 1 |
| bo7_detector.onnx | 640 | 1 × 8 × 8400 | 2 / 2 |

### AIOv10 release benchmark

The command-line runner measured 120 passes on a synthetic 640 × 640 BGRA buffer after four warmup passes. Times include preprocessing and decoding. The rate excludes model load, screen capture, UI and pointer output.

| Provider | Median | 95th percentile | Throughput |
| --- | ---: | ---: | ---: |
| Core ML | 1.97 ms | 2.29 ms | 497.0 fps |
| CPU | 13.41 ms | 13.64 ms | 74.4 fps |

### Original test limits

The build has no Developer ID notarization. The Mac did not grant the new app access to screen capture or input. These tests did not record a personal screen, post system mouse events, or run inside a game. The installed window was not inspected through Accessibility. The other 90 upstream models were not run. The minimum target of macOS 14 was not tested on a separate machine.

To verify a permitted live environment, grant Screen Recording in **Settings**, leave input and storage off, select the display, enable the player box and choose **Start live**. Confirm the crop and overlay align over a changing test image and **Stop** clears both. Global key and pointer checks require the additional permissions listed in the [guide](../README.md). Use a controlled local test surface with no actionable controls when checking pointer movement. Confirm release and emergency stop before enabling any click behavior.
