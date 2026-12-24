# NanoStats

Native Apple Silicon (`arm64`, macOS 13.0+) ultra-lightweight macOS menu bar system monitor, real-time ICMP ping monitor, and temperature-curve SMC fan controller.

## Highlights

- **Ultra-Low Idle Overhead (~0.3–0.5% CPU):** Uses native non-privileged ICMP sockets (`SOCK_DGRAM` + `IPPROTO_ICMP`), targeted IOKit property reads, coalesced menu bar redraws, and popover-only polling for heavy monitors.
- **Compact, Jitter-Free Menu Bar:** Fixed-width cells prevent horizontal shifting, featuring live sparklines with inline `%` labels, ping signal bars + compact `ms` readout, selectable network speed units (`Auto KB/s–MB/s`, `KB/s`, `MB/s`, `Auto Kbps–Mbps`, `Mbps`), CPU temperature, and compact fan RPM.
- **4-Tab Interactive Popover Dashboard (`Monitor` | `Apps` | `Devices` | `Fans`):**
  - **Monitor:** CPU P/E-core cluster usage, Apple Silicon AGX GPU utilization/VRAM, Memory & Swap pressure, Network throughput & ICMP Ping latency/jitter/packet loss, Power/SoC wattage & Battery health, and Thermal sensors.
  - **Apps:** Top CPU and RAM processes grouped cleanly by application.
  - **Devices:** Disk I/O, mounted volumes, and connected Bluetooth devices with battery levels.
  - **Fans:** Manual RPM control and a **CPU/GPU Temperature-Driven Auto Fan Curve** powered by the `NanoStatsFan` helper daemon (with `Ftst=1` unlock for Apple Silicon M3/M4+, hysteresis/smoothing, 95°C thermal safety override, and automatic restore on exit).
- **Customization & Convenience:** Native macOS System Settings–style customization window, right-click quick menu, and Launch at Login support.

## Requirements

- macOS 13.0 or later (Apple Silicon native; optional `--universal` build supported)
- Xcode Command Line Tools (`swiftc` — no full Xcode installation required)
- Administrator privileges (Touch ID / password) when using Manual Fan Control or Auto Fan Curve (`NanoStatsFan` writes to AppleSMC)
- First time using Fan Control: approve the `NanoStats Fan Helper` daemon in System Settings → General → Login Items & Extensions (macOS prompts for admin authorization once)

## Build & Install

```bash
# Build native arm64 app bundle
./build.sh

# Or build a Universal Binary (arm64 + x86_64)
./build.sh --universal

# Install to /Applications and launch
cp -R build/NanoStats.app /Applications/
open /Applications/NanoStats.app
```

## Project Structure

- `build.sh` — Builds `NanoStats.app` and `NanoStatsFan` helper using `swiftc` and ad-hoc signs the bundle.
- `Shared/SMC.swift` — Shared IOKit AppleSMC reader/writer and sensor discovery.
- `Sources/` — Main menu bar application (`main.swift`, `Monitors.swift`, `GPU.swift`, `Power.swift`, `Thermal.swift`, `Extras.swift`, `Settings.swift`, `Popover.swift`, `Updater.swift`).
- `Helper/FanControl.swift` — `NanoStatsFan` CLI & daemon for SMC manual fan speed and temperature-curve automation.
