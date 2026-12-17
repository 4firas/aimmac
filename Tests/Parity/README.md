# AimCore comparison against Windows source

Run from the Swift package root with a local [Aimmy checkout](https://github.com/Babyhamsta/Aimmy/tree/e79b0d0846e6a8f0346871a4e629574997ca7f86) at revision `e79b0d0846e6a8f0346871a4e629574997ca7f86`, the .NET 10 SDK and Apple Swift installed.

```sh
Tests/Parity/check.sh /path/to/Aimmy
```

The script builds the upstream C# math classes and native Swift sources in a temporary directory. It runs deterministic 50 Hz trajectories, including missed detections and crossing targets. It exits on the first discrepancy and removes the temporary build. The native app and SwiftPM tests do not depend on .NET.

| Comparison | Samples | Measured on Apple silicon |
| --- | ---: | --- |
| Four movement paths, EMA enabled, jitter off | 800 | All integer pointer deltas equal. Pre-rounding commands differed by less than 0.00001 px per axis. |
| Three prediction methods | 600 | Less than 0.00001 px per axis |
| Target centre and lock state with stickiness on and off | 800 | Exact |

These checks cover deterministic math. They do not exercise capture, inference, accessibility permissions or real mouse input.
