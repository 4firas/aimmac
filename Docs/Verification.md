# Release verification

Local build 0.1.0 on 17 December 2026. Apple silicon M5 Max, macOS 27.3, Apple Swift 6.4.4, ONNX Runtime 1.32.0. The upstream source and catalog are pinned to [e79b0d08](https://github.com/Babyhamsta/Aimmy/tree/e79b0d0846e6a8f0346871a4e629574997ca7f86).

## Tested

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

## AIOv10 release benchmark

The command-line runner measured 120 passes on a synthetic 640 × 640 BGRA buffer after four warmup passes. Times include preprocessing and decoding. The rate excludes model load, screen capture, UI and pointer output.

| Provider | Median | 95th percentile | Throughput |
| --- | ---: | ---: | ---: |
| Core ML | 1.97 ms | 2.29 ms | 497.0 fps |
| CPU | 13.41 ms | 13.64 ms | 74.4 fps |

## Still unverified

The build has no Developer ID notarization. The Mac did not grant the new app access to screen capture or input. These tests did not record a personal screen, post system mouse events, or run inside a game. The installed window was not inspected through Accessibility. The other 90 upstream models were not run. The minimum target of macOS 14 was not tested on a separate machine.

To verify a permitted live environment, grant Screen Recording in **Settings**, leave input and storage off, select the display, enable the player box and choose **Start live**. Confirm the crop and overlay align over a changing test image and **Stop** clears both. Global key and pointer checks require the additional permissions listed in the [guide](../README.md). Use a controlled local test surface with no actionable controls when checking pointer movement. Confirm release and emergency stop before enabling any click behavior.
